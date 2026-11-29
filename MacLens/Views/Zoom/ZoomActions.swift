import SwiftUI

nonisolated enum ZoomAction: String, ActionKey {
    case actualSize, zoomToFit, zoomIn, zoomOut, zoomToPercent, fitWidth, fitHeight, fillWindow

    var builtIn: [Trigger] {
        switch self {
        case .actualSize: [.key("0", .command)]
        case .zoomToFit: [.key("9", .command)]
        case .zoomIn: [.key("+", .command), .key("=", .command), .key("+", .numericPad), .mouse(.scrollUp, .command), .mouse(.scrollUp, [])]
        case .zoomOut: [.key("-", .command), .key("-", .numericPad), .mouse(.scrollDown, .command), .mouse(.scrollDown, [])]
        case .fitWidth: [.key("x", .option)]
        case .zoomToPercent, .fitHeight, .fillWindow: []
        }
    }

    var inMenu: Bool {
        switch self {
        case .actualSize, .zoomToFit, .zoomIn, .zoomOut, .zoomToPercent, .fitWidth, .fitHeight, .fillWindow: true
        }
    }

    var title: String {
        switch self {
        case .actualSize: String(localized: "Actual Size", table: "Zoom")
        case .zoomToFit: String(localized: "Zoom to Fit", table: "Zoom")
        case .zoomIn: String(localized: "Zoom In", table: "Zoom")
        case .zoomOut: String(localized: "Zoom Out", table: "Zoom")
        case .zoomToPercent: String(localized: "Zoom to Percent…", table: "Zoom")
        case .fitWidth: String(localized: "Fit Width", table: "Zoom")
        case .fitHeight: String(localized: "Fit Height", table: "Zoom")
        case .fillWindow: String(localized: "Fill Window", table: "Zoom")
        }
    }

    var group: ActionGroup {
        .view
    }
}

nonisolated enum ScrollAction: String, ActionKey {
    case pageDown, pageUp, scrollToTop, scrollToBottom

    var builtIn: [Trigger] {
        switch self {
        case .pageDown: [.key(KeyEquivalent.pageDown.character, [])]
        case .pageUp: [.key(KeyEquivalent.pageUp.character, []), .key(" ", .shift)]
        case .scrollToTop: [.key(KeyEquivalent.upArrow.character, .command)]
        case .scrollToBottom: [.key(KeyEquivalent.downArrow.character, .command)]
        }
    }

    var inMenu: Bool {
        switch self {
        case .pageDown, .pageUp, .scrollToTop, .scrollToBottom: false
        }
    }

    var title: String {
        switch self {
        case .pageDown: String(localized: "Page Down", table: "Settings")
        case .pageUp: String(localized: "Page Up", table: "Settings")
        case .scrollToTop: String(localized: "Scroll to Top", table: "Settings")
        case .scrollToBottom: String(localized: "Scroll to Bottom", table: "Settings")
        }
    }

    var group: ActionGroup {
        .view
    }
}

nonisolated extension Action {
    static let zoomActions: [Action] = ZoomAction.allCases.map { Action($0) }
    static let actualSize = Action(ZoomAction.actualSize)
    static let zoomToFit = Action(ZoomAction.zoomToFit)
    static let zoomIn = Action(ZoomAction.zoomIn)
    static let zoomOut = Action(ZoomAction.zoomOut)
    static let zoomToPercent = Action(ZoomAction.zoomToPercent)
    static let fitWidth = Action(ZoomAction.fitWidth)
    static let fitHeight = Action(ZoomAction.fitHeight)
    static let fillWindow = Action(ZoomAction.fillWindow)

    static let scrollActions: [Action] = ScrollAction.allCases.map { Action($0) }
    static let pageDown = Action(ScrollAction.pageDown)
    static let pageUp = Action(ScrollAction.pageUp)
    static let scrollToTop = Action(ScrollAction.scrollToTop)
    static let scrollToBottom = Action(ScrollAction.scrollToBottom)
}
