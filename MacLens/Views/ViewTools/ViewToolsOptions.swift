import Foundation

nonisolated enum ViewToolsOptions {
    static let escLeavesFullScreen = Option<Bool>("escLeavesFullScreen", true)
    static let background = Option<PictureBackground>("background", .windowColor)
    static let backgroundFillsPictureOnly = Option<Bool>("backgroundFillsPictureOnly", false)
    static let checkerboardOnlyBehindTransparency = Option<Bool>("checkerboardOnlyBehindTransparency", true)
    static let clicksStepPictures = Option<Bool>("clicksStepPictures", false)
    static let showsToolbar = Option<Bool>("showsToolbar", true)
    static let showsStatusBar = Option<Bool>("showsStatusBar", true)
    static let interfaceHidden = Option<Bool>("interfaceHidden", false)
    static let showsEdgeArrows = Option<Bool>("showsEdgeArrows", true)
    static let showsHoverBar = Option<Bool>("showsHoverBar", true)
    static let barLayout = Option<BarLayout>("barLayout", .standard)
    static let toolbarShow = Option<ToolbarShow>("toolbarShow", .iconOnly)
}

extension SettingsFile {
    static let viewToolsFields: [Field] = [
        Field(ViewToolsOptions.escLeavesFullScreen),
        Field(ViewToolsOptions.background),
        Field(ViewToolsOptions.backgroundFillsPictureOnly),
        Field(ViewToolsOptions.checkerboardOnlyBehindTransparency),
        Field(ViewToolsOptions.clicksStepPictures),
        Field(ViewToolsOptions.showsToolbar),
        Field(ViewToolsOptions.showsStatusBar),
        Field(ViewToolsOptions.interfaceHidden),
        Field(ViewToolsOptions.showsEdgeArrows),
        Field(ViewToolsOptions.showsHoverBar),
        Field(ViewToolsOptions.barLayout),
        Field(ViewToolsOptions.toolbarShow),
    ]
}
