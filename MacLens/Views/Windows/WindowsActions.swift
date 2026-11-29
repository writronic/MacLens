import Foundation
import SwiftUI

nonisolated enum WindowsAction: String, ActionKey {
    case newWindow, newTab, fitWindowToPicture, centerWindow, floatOnTop, closeWindow, sideBySide

    var builtIn: [Trigger] {
        switch self {
        case .newWindow: [.key("n", .command)]
        case .newTab: [.key("t", .command)]
        case .fitWindowToPicture, .centerWindow, .floatOnTop, .sideBySide: []
        case .closeWindow: Availability.systemClosesTabGroups ? [] : [.key("w", [.shift, .command])]
        }
    }

    var inMenu: Bool {
        switch self {
        case .centerWindow: !Availability.systemCentersWindows
        case .closeWindow: !Availability.systemClosesTabGroups
        default: true
        }
    }

    var title: String {
        switch self {
        case .newWindow: String(localized: "New Window", table: "Windows")
        case .newTab: String(localized: "New Tab", table: "Windows")
        case .fitWindowToPicture: String(localized: "Fit Window to Picture", table: "Windows")
        case .centerWindow: String(localized: "Center", table: "Windows")
        case .floatOnTop: String(localized: "Float on Top", table: "Windows")
        case .closeWindow: String(localized: "Close Window", table: "Windows")
        case .sideBySide: String(localized: "Side by Side", table: "Windows")
        }
    }

    var group: ActionGroup {
        switch self {
        case .newWindow, .newTab, .closeWindow: .file
        case .floatOnTop, .sideBySide: .view
        case .fitWindowToPicture, .centerWindow: .window
        }
    }
}

nonisolated extension Action {
    static let windowsActions: [Action] = WindowsAction.allCases.map { Action($0) }
    static let newWindow = Action(WindowsAction.newWindow)
    static let newTab = Action(WindowsAction.newTab)
    static let fitWindowToPicture = Action(WindowsAction.fitWindowToPicture)
    static let centerWindow = Action(WindowsAction.centerWindow)
    static let floatOnTop = Action(WindowsAction.floatOnTop)
    static let closeWindow = Action(WindowsAction.closeWindow)
    static let sideBySide = Action(WindowsAction.sideBySide)
}
