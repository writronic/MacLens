import AppKit
import Foundation

enum WelcomePage: Int, CaseIterable {
    case welcome
    case support
    case allSet

    var next: WelcomePage? { Self(rawValue: rawValue + 1) }

    var previous: WelcomePage? { Self(rawValue: rawValue - 1) }

    var isCentred: Bool { self == .support || self == .allSet }

    var warnsOnClose: Bool { self != .allSet }

    func title(bundle: Bundle) -> String {
        switch self {
        case .welcome: String(localized: "Welcome to MacLens", table: "Welcome", bundle: bundle)
        case .support: String(localized: "Help Writronic keep growing", table: "Welcome", bundle: bundle)
        case .allSet: String(localized: "You’re All Set", table: "Welcome", bundle: bundle)
        }
    }
}

enum WelcomeLayout {
    static let styleMask: NSWindow.StyleMask = [.titled, .closable]
    static let frameSize = NSSize(width: 1075, height: 694)
    static let columnWidth: CGFloat = 640
    static let padding: CGFloat = 28
    static let spacing: CGFloat = 16
    static let mottoGap: CGFloat = 6
    static let iconSize: CGFloat = 76
    static let tickSize: CGFloat = 64
    static let accessDot: CGFloat = 8
    static let accessGap: CGFloat = 8
    static let accessNameGap: CGFloat = 6
    static let accessLineMinHeight: CGFloat = 22
    static let cardGap: CGFloat = 8
    static let cardInset: CGFloat = 10
    static let cardRadius: CGFloat = 12
    static let dotCell: CGFloat = 20
    static let dotCurrent: CGFloat = 10
    static let dotOther: CGFloat = 7

    static var contentSize: NSSize {
        NSWindow.contentRect(forFrameRect: NSRect(origin: .zero, size: frameSize), styleMask: styleMask).size
    }

    static func dotDiameter(current: Bool) -> CGFloat { current ? dotCurrent : dotOther }

    static func dotColor(granted: Bool) -> NSColor { granted ? .systemGreen : .systemRed }
}
