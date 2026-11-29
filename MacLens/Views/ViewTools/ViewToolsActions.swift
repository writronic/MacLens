import SwiftUI

nonisolated enum ViewToolsAction: String, ActionKey {
    case rotateRight, rotateLeft, flipHorizontal, flipVertical, resetZoomAndRotation
    case nextBackground, hideInterface, toggleStatusBar

    var builtIn: [Trigger] {
        switch self {
        case .rotateRight: [.key("r", .command)]
        case .rotateLeft: [.key("l", .command)]
        case .flipHorizontal: [.key("f", [])]
        case .flipVertical: []
        case .resetZoomAndRotation: []
        case .nextBackground: [.key("b", [])]
        case .hideInterface: [.key("z", .option)]
        case .toggleStatusBar: [.key("/", .command)]
        }
    }

    var inMenu: Bool {
        switch self {
        case .rotateRight, .rotateLeft, .flipHorizontal, .flipVertical, .resetZoomAndRotation, .nextBackground, .hideInterface, .toggleStatusBar: true
        }
    }

    var title: String {
        switch self {
        case .rotateRight: String(localized: "Rotate Right", table: "ViewTools")
        case .rotateLeft: String(localized: "Rotate Left", table: "ViewTools")
        case .flipHorizontal: String(localized: "Flip Horizontal", table: "ViewTools")
        case .flipVertical: String(localized: "Flip Vertical", table: "ViewTools")
        case .resetZoomAndRotation: String(localized: "Reset Zoom and Rotation", table: "ViewTools")
        case .nextBackground: String(localized: "Next Background", table: "ViewTools")
        case .hideInterface: String(localized: "Hide Interface", table: "ViewTools")
        case .toggleStatusBar: String(localized: "Hide Status Bar", table: "ViewTools")
        }
    }

    var group: ActionGroup {
        switch self {
        case .rotateRight, .rotateLeft, .flipHorizontal, .flipVertical, .resetZoomAndRotation: .tools
        case .nextBackground, .hideInterface, .toggleStatusBar: .view
        }
    }
}

nonisolated extension Action {
    static let viewToolsActions: [Action] = ViewToolsAction.allCases.map { Action($0) }
    static let rotateRight = Action(ViewToolsAction.rotateRight)
    static let rotateLeft = Action(ViewToolsAction.rotateLeft)
    static let flipHorizontal = Action(ViewToolsAction.flipHorizontal)
    static let flipVertical = Action(ViewToolsAction.flipVertical)
    static let resetZoomAndRotation = Action(ViewToolsAction.resetZoomAndRotation)
    static let nextBackground = Action(ViewToolsAction.nextBackground)
    static let hideInterface = Action(ViewToolsAction.hideInterface)
    static let toggleStatusBar = Action(ViewToolsAction.toggleStatusBar)
}
