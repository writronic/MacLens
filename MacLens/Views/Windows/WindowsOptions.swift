nonisolated enum WindowsOptions {
    static let fitsWindow = Option<Bool>("fitsWindow", false)
    static let windowMargin = Option<Double>("windowMargin", 15, in: 0...100)
    static let keepsWindowCentered = Option<Bool>("keepsWindowCentered", false)
    static let floatsOnTop = Option<Bool>("floatsOnTop", false)
    static let showsFullPath = Option<Bool>("showsFullPath", false)
    static let opensSideBySide = Option<Bool>("opensSideBySide", false)
    static let showsOpenLastFileButton = Option<Bool>("showsOpenLastFileButton", false)
    static let showsPasteButton = Option<Bool>("showsPasteButton", false)
    static let viewerFrame = Option<String>("viewerFrame", "")
}
