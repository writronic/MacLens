import Foundation
import MacLensInterface

enum AdjustFilter: CaseIterable, Identifiable {
    case original, vivid, fade, noir, oldMovie, softPortrait, crispLandscape

    var id: Self { self }

    var title: String {
        switch self {
        case .original: String(localized: "Original", table: "Edit")
        case .vivid: String(localized: "Vivid", table: "Edit")
        case .fade: String(localized: "Fade", table: "Edit")
        case .noir: String(localized: "Noir", table: "Edit")
        case .oldMovie: String(localized: "Old Movie", table: "Edit")
        case .softPortrait: String(localized: "Soft Portrait", table: "Edit")
        case .crispLandscape: String(localized: "Crisp Landscape", table: "Edit")
        }
    }

    var adjustments: Adjustments {
        var set = Adjustments()
        switch self {
        case .original:
            break
        case .vivid:
            set.saturation = 30
            set.vibrance = 25
            set.contrast = 12
        case .fade:
            set.contrast = -18
            set.saturation = -25
            set.blacks = 15
            set.highlights = -10
        case .noir:
            set.blackAndWhite = true
            set.contrast = 35
            set.blacks = -15
            set.vignette = 30
        case .oldMovie:
            set.oldMovie = true
            set.grain = 30
            set.vignette = 35
        case .softPortrait:
            set.blur = 1
            set.highlights = -10
            set.shadows = 15
            set.temperature = 8
            set.vibrance = 8
        case .crispLandscape:
            set.clarity = 35
            set.sharpen = 25
            set.vibrance = 20
            set.contrast = 10
            set.dehaze = 15
        }
        return set
    }

    static func matching(_ adjustments: Adjustments) -> AdjustFilter? {
        allCases.first { $0.adjustments == adjustments }
    }
}
