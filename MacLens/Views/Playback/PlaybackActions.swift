import SwiftUI

nonisolated enum PlaybackAction: String, ActionKey {
    case playPause, videoBack, videoPause, videoForward, slideshow

    var builtIn: [Trigger] {
        switch self {
        case .playPause: [.key(" ", [])]
        case .videoBack: [.key("j", [])]
        case .videoPause: [.key("k", [])]
        case .videoForward: [.key("l", [])]
        case .slideshow: [.key("f", [.command, .shift])]
        }
    }

    var inMenu: Bool { self == .slideshow }

    var title: String {
        switch self {
        case .playPause: String(localized: "Play/Pause", table: "Settings")
        case .videoBack: String(localized: "Skip Back 10 Seconds", table: "Video")
        case .videoPause: String(localized: "Pause", table: "Video")
        case .videoForward: String(localized: "Skip Forward 10 Seconds", table: "Video")
        case .slideshow: String(localized: "Slideshow", table: "Playback")
        }
    }

    var group: ActionGroup {
        .view
    }
}

nonisolated extension Action {
    static let playbackActions: [Action] = PlaybackAction.allCases.map { Action($0) }
    static let playPause = Action(PlaybackAction.playPause)
    static let videoBack = Action(PlaybackAction.videoBack)
    static let videoPause = Action(PlaybackAction.videoPause)
    static let videoForward = Action(PlaybackAction.videoForward)
    static let slideshow = Action(PlaybackAction.slideshow)
}
