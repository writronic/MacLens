import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import SwiftUI

struct VideoStage: View {
    let url: URL
    let context: ViewerContext
    @AppStorage(KeymapOptions.scrolling.key) private var scrolling = KeymapOptions.scrolling.fallback
    @ObservedObject private var keymaps = StoredKeymap.shared
    @Environment(\.contactSheetShows) private var sheetShows
    @Environment(\.slideshowRuns) private var slideshowRuns
    @Environment(\.videoEngine) private var engine
    @StateObject private var video = VideoModel()
    @State private var holder = Holder()

    private final class Holder {
        weak var window: NSWindow?
    }

    var body: some View {
        VideoWheel(
            keymap: keymaps.keymap, scrolling: scrolling, content: VideoFace(url: url, video: video, slideshowRuns: slideshowRuns), bar: video.bar,
            contextMenu: { [zoom = context.zoom, video, sheetShows, url] in
                if sheetShows { return nil }
                if case .cannotPlay = video.state { return nil }
                return zoom.pictureMenu(url)
            }
        ) { [model = context.model] in
            if $0 < 0 { model.previous() } else { model.next() }
        } perform: { [chain = context.chain] in
            _ = chain.perform($0, repeated: false, at: $1)
        }
        .background(WindowAccess { [holder] in holder.window = $0 })
        .preference(key: VideoClockKey.self, value: VideoClock(bar: video.bar))
        .task(id: url) {
            video.connect(engine, defaults: context.model.defaults, messages: context.messages)
            video.slideshowRuns = { [slideshow = context.slideshow] in slideshow.isRunning }
            video.join(context.chain)
            await video.show(url)
        }
        .onDisappear { video.leave() }
        .onChange(of: sheetShows) { if $0 { video.pause() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in video.pause() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in video.quit() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow) === holder.window { video.stop() }
        }
    }
}

nonisolated struct VideoClock: Equatable {
    let bar: VideoBarModel?

    static func == (left: Self, right: Self) -> Bool { left.bar === right.bar }
}

struct VideoClockKey: PreferenceKey {
    nonisolated static var defaultValue: VideoClock { VideoClock(bar: nil) }
    nonisolated static func reduce(value: inout VideoClock, nextValue: () -> VideoClock) {
        let next = nextValue()
        if next.bar != nil { value = next }
    }
}

struct VideoFace: View {
    let url: URL
    @ObservedObject var video: VideoModel
    var slideshowRuns = false

    var body: some View {
        face.onChange(of: slideshowRuns) { if $0 { video.stop() } }
    }

    @ViewBuilder private var face: some View {
        switch video.state {
        case .poster:
            picture.overlay {
                if video.isStarting {
                    ProgressView()
                        .controlSize(.large)
                        .colorScheme(.dark)
                        .frame(width: VideoStartOverlay.discSide, height: VideoStartOverlay.discSide)
                        .background(.black.opacity(0.45), in: Circle())
                } else if !slideshowRuns {
                    VideoStartOverlay { video.play() }
                }
            }
        case .apple(let player):
            picture.overlay { AppleVideoView(player: player, waitsForFrame: video.poster != nil) }
        case .engine:
            if let surface = video.surface, let bar = video.bar {
                ZStack(alignment: .bottom) {
                    EngineSurface(view: surface)
                    VideoControlBar(model: bar)
                }
                .coordinateSpace(name: VideoControlBar.space)
                .onContinuousHover { phase in
                    if case .active = phase { bar.pointerMoved() }
                }
            }
        case .cannotPlay:
            VideoCannotPlay(url: url, poster: video.poster, engineFailed: video.engineFailed)
        }
    }

    @ViewBuilder private var picture: some View {
        if let poster = video.poster {
            Image(decorative: poster, scale: 1)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
        } else {
            Color.black
        }
    }
}

nonisolated enum SlideshowRunsKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

nonisolated enum ContactSheetShowsKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    var slideshowRuns: Bool {
        get { self[SlideshowRunsKey.self] }
        set { self[SlideshowRunsKey.self] = newValue }
    }

    var contactSheetShows: Bool {
        get { self[ContactSheetShowsKey.self] }
        set { self[ContactSheetShowsKey.self] = newValue }
    }
}
