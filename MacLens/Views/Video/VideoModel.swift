import AVFoundation
import AppKit
import Combine
import CoreGraphics
import CoreMedia
import Foundation
import MacLensInterface

final class VideoModel: ObservableObject {
    enum State {
        case poster
        case apple(AVPlayer)
        case engine(any VideoEnginePlaying)
        case cannotPlay
    }

    nonisolated struct Check: Sendable {
        let playable: Bool
        let hasVideoTrack: Bool
        let frame: CGImage?

        var plays: Bool { playable && (frame != nil || !hasVideoTrack) }
    }

    private struct Route {
        let store: any VideoEngineStoring
        let defaults: UserDefaults
        let messages: MessageModel
        let marker: EngineCrashMarker

        var choice: VideoEngineChoice { VideoOptions.engine.read(defaults) }
    }

    static let skipSeconds = 10.0
    private static let posterSide = 2560

    @Published private(set) var state = State.poster
    @Published private(set) var poster: CGImage?
    @Published private(set) var isStarting = false
    private(set) var bar: VideoBarModel?
    private(set) var surface: NSView?
    private(set) var engineFailed = false
    private(set) var starting: Task<Void, Never>?
    private(set) var closing: Task<Void, Never>?
    private let check: (URL) async -> Check
    private let makePlayer: (URL) -> AVPlayer
    private var url: URL?
    private var checking = false
    private var playsWhenChecked = false
    private var hasLeft = false
    private var engineNoteShows = false
    private var watches: Set<AnyCancellable> = []
    private var route: Route?
    private var knownChoice = VideoEngineChoice.apple
    private var choiceWatch: AnyCancellable?
    private var eventWatch: Task<Void, Never>?
    private var storeWatch: Task<Void, Never>?
    private var displayHold: (any NSObjectProtocol)?
    var slideshowRuns: () -> Bool = { false }

    init(check: @escaping (URL) async -> Check = { await VideoModel.check($0) }, makePlayer: @escaping (URL) -> AVPlayer = { AVPlayer(url: $0) }) {
        self.check = check
        self.makePlayer = makePlayer
    }

    var holdsDisplay: Bool { displayHold != nil }

    func connect(_ store: any VideoEngineStoring, defaults: UserDefaults, messages: MessageModel, run: String = EngineCrashMarker.thisRun) {
        guard route == nil else { return }
        let route = Route(store: store, defaults: defaults, messages: messages, marker: EngineCrashMarker(defaults: defaults, run: run))
        self.route = route
        knownChoice = route.choice
        choiceWatch = defaults.changes { [weak self] in
            self?.followChoice()
        }
    }

    func show(_ url: URL) async {
        stop()
        self.url = url
        engineFailed = false
        engineNoteShows = false
        poster = nil
        state = .poster
        checking = true
        if let route, await engineIsEffective(route) {
            guard !Task.isCancelled else { return }
            checking = false
            if playsWhenChecked {
                play()
            } else {
                await showPoster(of: url, from: route.store)
            }
            return
        }
        guard !Task.isCancelled else { return }
        await checkOnApple(url)
    }

    func play() {
        guard case .poster = state, !isStarting else { return }
        guard !checking else {
            playsWhenChecked = true
            return
        }
        guard let url else { return }
        if let route, route.choice == .maclens {
            start(url, route)
        } else {
            playOnApple(url)
        }
    }

    func perform(_ action: Action, repeated: Bool) -> Bool? {
        guard !hasLeft, !slideshowRuns() else { return nil }
        switch action {
        case .playPause: if !repeated { toggle() }
        case .videoBack: if !repeated { skip(by: -Self.skipSeconds) }
        case .videoPause: if !repeated { pause() }
        case .videoForward: if !repeated { skip(by: Self.skipSeconds) }
        default: return nil
        }
        return true
    }

    func escape() -> Bool {
        guard !slideshowRuns() else { return false }
        switch state {
        case .apple(let player):
            guard player.rate != 0 else { return false }
            player.pause()
            return true
        case .engine:
            guard let bar, bar.isPlaying else { return false }
            bar.pause()
            return true
        case .poster, .cannotPlay:
            return false
        }
    }

    func pause() {
        playsWhenChecked = false
        if isStarting { cancelStart() }
        switch state {
        case .apple(let player): player.pause()
        case .engine: bar?.pause()
        case .poster, .cannotPlay: break
        }
    }

    func stop() {
        playsWhenChecked = false
        cancelStart()
        switch state {
        case .apple: finish(as: .poster)
        case .engine: release(as: .poster)
        case .poster, .cannotPlay: break
        }
    }

    func quit() {
        guard case .engine(let player) = state else { return stop() }
        route?.marker.clear()
        holdDisplay(false)
        player.stopNow()
        state = .poster
    }

    func join(_ chain: ActionChain) {
        hasLeft = false
        chain.join(.video) { [weak self] action, repeated, _ in self?.perform(action, repeated: repeated) }
        chain.joinEscape(.video) { [weak self] in self?.escape() ?? false }
    }

    func leave() {
        hasLeft = true
        stop()
    }

    private func toggle() {
        switch state {
        case .poster: play()
        case .apple(let player): if player.rate != 0 { player.pause() } else { player.play() }
        case .engine: bar?.togglePlaying()
        case .cannotPlay: break
        }
    }

    private func skip(by seconds: Double) {
        switch state {
        case .apple(let player):
            guard let item = player.currentItem else { return }
            let length = item.duration.seconds
            let target = max(0, player.currentTime().seconds + seconds)
            player.seek(to: CMTime(seconds: length.isFinite ? min(target, length) : target, preferredTimescale: 600))
        case .engine:
            bar?.skip(by: seconds)
        case .poster, .cannotPlay:
            break
        }
    }

    private func checkOnApple(_ url: URL, keepsFrame: Bool = false) async {
        let result: Check
        if keepsFrame {
            result = await Task { await self.check(url) }.value
        } else {
            result = await check(url)
        }
        guard !Task.isCancelled else {
            if keepsFrame, self.url == url, poster == nil, case .poster = state { poster = result.frame }
            return
        }
        checking = false
        poster = result.frame
        guard result.plays else {
            if engineNoteShows { route?.messages.hide() }
            engineNoteShows = false
            state = .cannotPlay
            return
        }
        engineNoteShows = false
        if playsWhenChecked { play() }
    }

    private func playOnApple(_ url: URL) {
        let player = makePlayer(url)
        player.actionAtItemEnd = .pause
        watch(player)
        state = .apple(player)
        player.play()
    }

    private func watch(_ player: AVPlayer) {
        guard let item = player.currentItem else { return }
        let center = NotificationCenter.default
        center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.finish(as: .poster) }
            .store(in: &watches)
        center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.finish(as: .cannotPlay) }
            .store(in: &watches)
        item.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] in if $0 == .failed { self?.finish(as: .cannotPlay) } }
            .store(in: &watches)
    }

    private func finish(as next: State) {
        guard case .apple(let player) = state else { return }
        watches = []
        player.pause()
        player.replaceCurrentItem(with: nil)
        state = next
    }

    private func engineIsEffective(_ route: Route) async -> Bool {
        if route.defaults.bool(forKey: EngineCrashMarker.noticeKey) {
            route.defaults.removeObject(forKey: EngineCrashMarker.noticeKey)
            if route.choice == .apple { route.messages.show(Self.couldNotLoad) }
        }
        guard route.choice == .maclens else { return false }
        let first = await Self.firstState(route.store)
        if let first, VideoEngineRowModel.isInstalled(first) { return true }
        guard !Task.isCancelled else { return false }
        fallBack(route, unloadable: first.map(VideoEngineRowModel.cannotLoad) ?? false)
        return false
    }

    private func showPoster(of url: URL, from store: any VideoEngineStoring) async {
        let found = try? await store.poster(of: url, side: Self.posterSide)
        guard !Task.isCancelled, self.url == url, case .poster = state else { return }
        poster = found
    }

    private func start(_ url: URL, _ route: Route) {
        isStarting = true
        route.marker.set()
        starting = Task { [weak self] in
            let first = await Self.firstState(route.store)
            let installed = first.map { VideoEngineRowModel.isInstalled($0) } ?? false
            let made = installed ? try? await route.store.makePlayer() : nil
            guard let self, !Task.isCancelled else {
                await made?.close()
                return
            }
            isStarting = false
            guard let made else {
                route.marker.clear()
                if installed { engineFailed = true }
                fallBack(route, unloadable: installed && !VideoEngineRowModel.restartPending(first))
                checking = true
                playsWhenChecked = true
                await checkOnApple(url, keepsFrame: true)
                return
            }
            attach(made, url, route)
        }
    }

    private func attach(_ player: any VideoEnginePlaying, _ url: URL, _ route: Route) {
        let surface = EngineSurface.makeView()
        let bar = VideoBarModel(
            player: player,
            isFullScreen: { [weak surface] in surface?.window?.styleMask.contains(.fullScreen) ?? false },
            toggleFullScreen: { [weak surface] in surface?.window?.toggleFullScreen(nil) }
        )
        bar.$isPlaying.sink { [weak self] in self?.holdDisplay($0) }.store(in: &watches)
        self.surface = surface
        self.bar = bar
        state = .engine(player)
        player.open(url, in: surface)
        eventWatch = Task { [weak self] in
            for await event in player.events { self?.receive(event) }
        }
        storeWatch = Task { [weak self] in
            for await next in route.store.states() where !VideoEngineRowModel.isInstalled(next) {
                self?.engineWentAway(url, route, next)
                return
            }
        }
        bar.play()
    }

    private func receive(_ event: VideoPlayerEvent) {
        switch event {
        case .firstFrame:
            engineFailed = false
            route?.marker.clear()
        case .ended: release(as: .poster)
        case .failed:
            engineFailed = true
            release(as: .cannotPlay)
        case .time, .playing, .tracks: bar?.receive(event)
        }
    }

    private func engineWentAway(_ url: URL, _ route: Route, _ now: VideoEngineState) {
        release(as: .poster)
        fallBack(route, unloadable: VideoEngineRowModel.cannotLoad(now))
        checking = true
        starting = Task { [weak self] in await self?.checkOnApple(url, keepsFrame: true) }
    }

    private func release(as next: State) {
        guard case .engine(let player) = state else { return }
        route?.marker.clear()
        watches = []
        eventWatch?.cancel()
        storeWatch?.cancel()
        holdDisplay(false)
        let kept = surface
        surface = nil
        bar = nil
        state = next
        closing = Task {
            await player.close()
            withExtendedLifetime(kept) {}
        }
    }

    private func cancelStart() {
        if starting != nil { checking = false }
        starting?.cancel()
        starting = nil
        guard isStarting else { return }
        isStarting = false
        route?.marker.clear()
        guard poster == nil, let url, let store = route?.store else { return }
        Task { [weak self] in
            guard let self, self.url == url, !hasLeft else { return }
            await showPoster(of: url, from: store)
        }
    }

    private func fallBack(_ route: Route, unloadable: Bool) {
        route.defaults.set(VideoEngineChoice.apple.rawValue, forKey: VideoOptions.engine.key)
        route.messages.show(Self.couldNotLoad)
        engineNoteShows = unloadable
    }

    private static var couldNotLoad: String {
        String(localized: "MacLens’s engine could not load. Videos use Apple’s engine.", table: "VideoEngine")
    }

    private func followChoice() {
        guard let route else { return }
        let choice = route.choice
        defer { knownChoice = choice }
        guard choice != knownChoice, case .cannotPlay = state else { return }
        state = .poster
        guard let url else { return }
        if choice == .apple {
            checking = true
            starting = Task { [weak self] in await self?.checkOnApple(url, keepsFrame: true) }
        } else {
            let store = route.store
            Task { [weak self] in await self?.showPoster(of: url, from: store) }
        }
    }

    private func holdDisplay(_ holds: Bool) {
        if holds, displayHold == nil {
            displayHold = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Playing a video")
        } else if !holds, let displayHold {
            ProcessInfo.processInfo.endActivity(displayHold)
            self.displayHold = nil
        }
    }

    private static func firstState(_ store: any VideoEngineStoring) async -> VideoEngineState? {
        for await state in store.states() { return state }
        return nil
    }

    @concurrent nonisolated static func check(_ url: URL) async -> Check {
        let asset = AVURLAsset(url: url)
        guard let (playable, tracks) = try? await asset.load(.isPlayable, .tracks), playable else {
            return Check(playable: false, hasVideoTrack: false, frame: nil)
        }
        guard tracks.contains(where: { $0.mediaType == .video }) else {
            return Check(playable: true, hasVideoTrack: false, frame: nil)
        }
        guard !Task.isCancelled else { return Check(playable: true, hasVideoTrack: true, frame: nil) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let frame = try? await generator.image(at: .zero).image
        return Check(playable: true, hasVideoTrack: true, frame: frame)
    }
}
