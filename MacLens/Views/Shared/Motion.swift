import AppKit
import SwiftUI

enum Motion {
    static func animation(_ animation: Animation?, reduced: Bool) -> Animation? {
        reduced ? nil : animation
    }
}

enum Contrast {
    static let strongBorderColor = NSColor(name: nil) {
        NSColor(white: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 1 : 0, alpha: 0.75)
    }

    static func border(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? Color(nsColor: strongBorderColor) : MessageOverlay.border
    }

    static func width(_ normal: CGFloat, _ contrast: ColorSchemeContrast) -> CGFloat {
        contrast == .increased ? max(normal, 1) : normal
    }
}
