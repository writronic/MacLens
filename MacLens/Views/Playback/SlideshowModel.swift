import AppKit
import Combine
import Foundation
import MacLensInterface

@MainActor
final class SlideshowModel: ObservableObject {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    struct Hooks {
        let isFullScreen: @MainActor () -> Bool
        let toggleFullScreen: @MainActor () -> Void
        let beginActivity: @MainActor () -> any NSObjectProtocol
        let endActivity: @MainActor (any NSObjectProtocol) -> Void
        let hidePointer: @MainActor () -> Void
        let fade: @MainActor (URL) -> Void

        static func live(window: @escaping @MainActor () -> NSWindow?, fade: @escaping @MainActor (URL) -> Void) -> Hooks {
            Hooks(
                isFullScreen: { window()?.styleMask.contains(.fullScreen) ?? false },
                toggleFullScreen: { window()?.toggleFullScreen(nil) },
                beginActivity: { ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Slideshow") },
                endActivity: { ProcessInfo.processInfo.endActivity($0) },
                hidePointer: { NSCursor.setHiddenUntilMouseMoves(true) },
                fade: fade
            )
        }
    }

    static let pointerRest = Duration.seconds(3)

    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    @Published private(set) var canStart = false
    private(set) var timer: Task<Void, Never>?
    private(set) var hiding: Task<Void, Never>?
    private let sleep: Sleep
    private var viewer: ViewerModel?
    private var hooks: Hooks?
    private var activity: (any NSObjectProtocol)?
    private var startedFullScreen = false
    private var entered = false
    private var leavesOnEnter = false
    private var awaitsEnter = false
    private var timed: URL?
    private var filesWatch: AnyCancellable?
    private var contentWatch: AnyCancellable?

    init(sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    func bind(_ viewer: ViewerModel, hooks: Hooks) {
        self.viewer = viewer
        self.hooks = hooks
        filesWatch = viewer.$files.map { $0.count >= 2 }.removeDuplicates().sink { [weak self] in self?.canStart = $0 }
    }

    var canToggle: Bool { isRunning || canStart }

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    func start() {
        guard let hooks, !isRunning, canStart else { return }
        isRunning = true
        isPaused = false
        leavesOnEnter = false
        activity = hooks.beginActivity()
        startedFullScreen = hooks.isFullScreen()
        awaitsEnter = !startedFullScreen
        if startedFullScreen { began() } else { hooks.toggleFullScreen() }
    }

    func stop(restoring: Bool = true) {
        guard isRunning else { return }
        isRunning = false
        isPaused = false
        leavesOnEnter = restoring && awaitsEnter && !entered
        awaitsEnter = false
        entered = false
        timed = nil
        timer?.cancel()
        timer = nil
        cancelRest()
        contentWatch = nil
        if let activity { hooks?.endActivity(activity) }
        activity = nil
        if restoring, !startedFullScreen, hooks?.isFullScreen() == true { hooks?.toggleFullScreen() }
    }

    func didEnterFullScreen() {
        guard isRunning else {
            guard leavesOnEnter else { return pointerMoved() }
            leavesOnEnter = false
            if hooks?.isFullScreen() == true { hooks?.toggleFullScreen() }
            return
        }
        guard !entered else { return }
        began()
    }

    func didExitFullScreen() {
        cancelRest()
        leavesOnEnter = false
        awaitsEnter = false
        guard entered else { return }
        stop(restoring: false)
    }

    func windowWillClose() {
        cancelRest()
        stop(restoring: false)
    }

    func escape() -> Bool {
        guard isRunning else { return false }
        stop()
        return true
    }

    func perform(_ action: Action, repeated: Bool) -> Bool? {
        switch action {
        case .playPause:
            guard isRunning else { return nil }
            if !repeated { togglePause() }
            return true
        case .slideshow:
            if !repeated { toggle() }
            return true
        default:
            return nil
        }
    }

    func pointerMoved() {
        guard hooks?.isFullScreen() == true else { return }
        hiding?.cancel()
        hiding = Task { [weak self, sleep] in
            try? await sleep(Self.pointerRest)
            guard !Task.isCancelled, !NSWorkspace.shared.isVoiceOverEnabled else { return }
            self?.hooks?.hidePointer()
        }
    }

    private func cancelRest() {
        hiding?.cancel()
        hiding = nil
    }

    private func began() {
        guard let viewer else { return }
        entered = true
        contentWatch = viewer.$content.sink { [weak self] in self?.consider($0) }
    }

    private func togglePause() {
        guard entered, let viewer else { return }
        isPaused.toggle()
        let text = isPaused ? String(localized: "Slideshow Paused", table: "Playback") : String(localized: "Slideshow Resumed", table: "Playback")
        viewer.messages.show(text, for: .seconds(2))
        if isPaused {
            timer?.cancel()
            timer = nil
        } else {
            startTimer()
        }
    }

    private func consider(_ content: ViewerModel.Content) {
        guard isRunning else { return }
        switch content {
        case .empty, .emptyFolder: return stop()
        default: break
        }
        guard let url = url(of: content), viewer?.showsFile(url) == true, url != timed else { return }
        timed = url
        hooks?.hidePointer()
        startTimer()
    }

    private func url(of content: ViewerModel.Content) -> URL? {
        switch content {
        case .picture(_, let request): return request.url
        case .video(let url): return url
        case .cannotOpen(let name, _):
            guard let viewer, viewer.files.indices.contains(viewer.index) else { return nil }
            let file = viewer.files[viewer.index]
            return file.lastPathComponent == name ? file : nil
        case .empty, .loading, .emptyFolder: return nil
        }
    }

    private func startTimer() {
        timer?.cancel()
        timer = nil
        guard isRunning, !isPaused, let viewer else { return }
        let seconds = PlaybackOptions.slideshowInterval.read(viewer.defaults)
        timer = Task { [weak self, sleep] in
            do { try await sleep(.seconds(seconds)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.step()
        }
    }

    private func step() {
        guard let viewer, let hooks, viewer.files.count >= 2 else { return stop() }
        let before = viewer.index
        let target = viewer.nextStop
        let landing = target % viewer.files.count
        guard landing != before else { return stop() }
        timed = nil
        hooks.fade(viewer.files[landing])
        let move: @MainActor () -> Void = { viewer.go(to: target, forward: true, pressed: false) }
        if viewer.edit.asksLeaveWithCancel?(move, { [weak self] in if self?.isRunning == true { self?.isPaused = true } }) == true { return }
        move()
        if viewer.index == before, viewer.archives.session?.waiting == nil { stop() }
    }
}
