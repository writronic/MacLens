nonisolated enum EscapeRoute: Equatable {
    case leaveFullScreen
    case ignore

    static func resolve(isFullScreen: Bool, leavesFullScreen: Bool, isRepeat: Bool) -> EscapeRoute {
        isFullScreen && leavesFullScreen && !isRepeat ? .leaveFullScreen : .ignore
    }
}
