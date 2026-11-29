import Foundation
import SwiftUI

nonisolated enum InspectorAction: String, ActionKey {
    case showInspector
    case removeRating, oneStar, twoStars, threeStars, fourStars, fiveStars

    static let ratings: [InspectorAction] = [.removeRating, .oneStar, .twoStars, .threeStars, .fourStars, .fiveStars]

    var stars: Int? { Self.ratings.firstIndex(of: self) }

    var builtIn: [Trigger] {
        guard let stars else { return [.key("i", .command)] }
        let digit = Character(String(stars))
        return [.key(digit, []), .key(digit, .numericPad)]
    }

    var inMenu: Bool { self == .showInspector }

    static func title(stars: Int) -> String {
        switch stars {
        case 1: String(localized: "1 Star", table: "Inspector")
        case 2: String(localized: "2 Stars", table: "Inspector")
        case 3: String(localized: "3 Stars", table: "Inspector")
        case 4: String(localized: "4 Stars", table: "Inspector")
        case 5: String(localized: "5 Stars", table: "Inspector")
        default: String(localized: "Remove Rating", table: "Inspector")
        }
    }

    var title: String {
        if let stars { Self.title(stars: stars) } else { String(localized: "Show Inspector", table: "Inspector") }
    }

    var group: ActionGroup {
        .tools
    }
}

nonisolated extension Action {
    static let inspectorActions: [Action] = InspectorAction.allCases.map { Action($0) }
    static let showInspector = Action(InspectorAction.showInspector)
    static let removeRating = Action(InspectorAction.removeRating)
    static let oneStar = Action(InspectorAction.oneStar)
    static let twoStars = Action(InspectorAction.twoStars)
    static let threeStars = Action(InspectorAction.threeStars)
    static let fourStars = Action(InspectorAction.fourStars)
    static let fiveStars = Action(InspectorAction.fiveStars)
}
