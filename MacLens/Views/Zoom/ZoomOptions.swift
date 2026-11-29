import Foundation

nonisolated enum FitMode: String, CaseIterable, Sendable {
    case window
    case width
    case height
    case fill

    var scrolls: Bool { self == .width || self == .height }

    var title: String {
        switch self {
        case .window: ZoomAction.zoomToFit.title
        case .width: ZoomAction.fitWidth.title
        case .height: ZoomAction.fitHeight.title
        case .fill: ZoomAction.fillWindow.title
        }
    }
}

nonisolated struct ZoomOptions: Equatable, Sendable {
    nonisolated enum DoubleClick: String, Sendable {
        case zoomToFit
        case fitOrActualSize
        case fullScreen
        case nothing = "none"
    }

    static let noZoomBelowFit = Option<Bool>("zoomNoZoomBelowFit", true)
    static let enlargesSmallPictures = Option<Bool>("zoomEnlargesSmallPictures", false)
    static let resetsOnPictureChange = Option<Bool>("zoomResetsOnPictureChange", true)
    static let speed = Option<Double>("zoomSpeed", 0.15, in: 0.1...1.5)
    static let step = Option<Double>("zoomStep", 20, in: 5...100)
    static let doubleClick = Option<DoubleClick>("zoomDoubleClick", .zoomToFit)
    static let fit = Option<FitMode>("zoomFit", .window)
    static let animates = Option<Bool>("zoomAnimates", true)
    static let sharpPixels = Option<Bool>("zoomSharpPixels", false)
    static let showsPercentage = Option<Bool>("zoomShowsPercentage", false)
    static let showsNavigator = Option<Bool>("zoomShowsNavigator", true)

    var noZoomBelowFit = Self.noZoomBelowFit.fallback
    var enlargesSmallPictures = Self.enlargesSmallPictures.fallback
    var resetsOnPictureChange = Self.resetsOnPictureChange.fallback
    var speed = Self.speed.fallback
    var step = Self.step.fallback
    var doubleClick = Self.doubleClick.fallback
    var fit = Self.fit.fallback
    var animates = Self.animates.fallback
    var sharpPixels = Self.sharpPixels.fallback
}

extension SettingsFile {
    static let zoomFields: [Field] = [
        Field(ZoomOptions.showsPercentage),
        Field(ZoomOptions.noZoomBelowFit),
        Field(ZoomOptions.enlargesSmallPictures),
        Field(ZoomOptions.resetsOnPictureChange),
        Field(ZoomOptions.speed),
        Field(ZoomOptions.step),
        Field(ZoomOptions.doubleClick),
        Field(ZoomOptions.showsNavigator),
        Field(ZoomOptions.fit),
        Field(ZoomOptions.animates),
        Field(ZoomOptions.sharpPixels),
    ]
}
