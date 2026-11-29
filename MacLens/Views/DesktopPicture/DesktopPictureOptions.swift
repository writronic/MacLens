import Foundation

nonisolated enum DesktopPictureOptions {
    nonisolated enum Style: String, Sendable, CaseIterable {
        case fill, fit, stretch, center, tile
    }

    static let option = Option<Style>("desktopPictureOption", .fill)
    static let showsMenuItems = Option<Bool>("showsSetDesktopPicture", true)
}
