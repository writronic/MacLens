import AVFoundation
import Combine
import CoreGraphics
import Foundation
import MacLensInterface

@MainActor
final class MotionPhotoModel: ObservableObject {
    enum State: Equatable {
        case none
        case still(MotionClip)
        case unextracted(MotionClipKind)
        case playing(MotionClip)
    }

    typealias MakePlayer = @MainActor (URL) -> AVPlayer
    typealias FirstFrame = @MainActor (ClipLayer, AVPlayer) -> AnyPublisher<Void, Never>

    @Published private(set) var state = State.none
    @Published var animates = false {
        didSet { if animates { stop() } }
    }
    @Published var isCovered = false {
        didSet { if isCovered { stop() } }
    }
    @Published var isCropping = false {
        didSet { if isCropping { stop() } }
    }
    var slideshowRuns: @MainActor () -> Bool = { false }
    private(set) var lookup: Task<Void, Never>?
    private(set) var player: AVPlayer?
    private(set) var layer: ClipLayer?
    private let finder: any MotionPhotoFinding
    private let zoom: ZoomModel
    private let messages: MessageModel
    private let defaults: UserDefaults
    private let makePlayer: MakePlayer
    private let firstFrame: FirstFrame
    private var followed: (request: ImageRequest, image: CGImage, isComplete: Bool)?
    private var session = 0
    private var waitsForScroller = false
    private var watches: Set<AnyCancellable> = []
    private var cropWatch: AnyCancellable?

    init(
        finder: any MotionPhotoFinding, zoom: ZoomModel, messages: MessageModel, defaults: UserDefaults,
        cropping: some Publisher<Bool, Never> = Empty<Bool, Never>(),
        makePlayer: @escaping MakePlayer = { AVPlayer(playerItem: AVPlayerItem(url: $0)) },
        firstFrame: @escaping FirstFrame = MotionPhotoModel.firstFrame
    ) {
        self.finder = finder
        self.zoom = zoom
        self.messages = messages
        self.defaults = defaults
        self.makePlayer = makePlayer
        self.firstFrame = firstFrame
        cropWatch = cropping.removeDuplicates().sink { [weak self] in self?.isCropping = $0 }
    }

    static func firstFrame(_ layer: ClipLayer, _ player: AVPlayer) -> AnyPublisher<Void, Never> {
        layer.publisher(for: \.isReadyForDisplay).filter { $0 }.map { _ in }
            .merge(with: player.publisher(for: \.timeControlStatus).filter { $0 == .playing }.map { _ in })
            .eraseToAnyPublisher()
    }

    var badgeKind: MotionClipKind? {
        guard !animates, !isCovered, !isCropping, !slideshowRuns() else { return nil }
        switch state {
        case .none: return nil
        case .still(let clip), .playing(let clip): return clip.kind
        case .unextracted(let kind): return kind
        }
    }

    var isPlaying: Bool {
        if case .playing = state { return true }
        return false
    }

    func follow(_ content: ViewerModel.Content) {
        guard case .picture(let decoded, let request) = content else {
            followed = nil
            return leave()
        }
        let old = followed
        let same = old.map { $0.request.url == request.url && $0.request.page == request.page } ?? false
        guard decoded.isComplete else {
            guard !same else { return }
            followed = (request, decoded.image, false)
            return leave()
        }
        followed = (request, decoded.image, true)
        if let old, same, old.isComplete, request != old.request || decoded.image === old.image { return }
        let reloaded = same && old?.isComplete == true
        leave()
        look(at: request.url, plays: !reloaded && PlaybackOptions.autoplayMotionPhotos.read(defaults), retried: false)
    }

    func perform(_ action: Action, repeated: Bool) -> Bool? {
        guard action == .playPause, badgeKind != nil else { return nil }
        if !repeated { toggle() }
        return true
    }

    func escape() -> Bool {
        guard isPlaying else { return false }
        stop()
        return true
    }

    func toggle() {
        if isPlaying { stop() } else { play() }
    }

    func play() {
        guard !animates, !isCovered, !isCropping, !slideshowRuns() else { return }
        switch state {
        case .still(let clip):
            start(clip)
        case .unextracted:
            guard lookup == nil, let url = followed?.request.url else { return }
            look(at: url, plays: true, retried: true)
        case .none, .playing:
            break
        }
    }

    func stop() {
        waitsForScroller = false
        guard case .playing(let clip) = state else { return }
        halt()
        state = .still(clip)
    }

    func scrollerArrived() {
        guard waitsForScroller else { return }
        waitsForScroller = false
        play()
    }

    func close() {
        followed = nil
        leave()
    }

    private func start(_ clip: MotionClip) {
        guard let scroller = zoom.scroller else {
            waitsForScroller = true
            return
        }
        let player = makePlayer(clip.movie)
        player.actionAtItemEnd = .pause
        let layer = ClipLayer()
        layer.player = player
        scroller.attach(clip: layer)
        zoom.isFrozen = true
        self.player = player
        self.layer = layer
        state = .playing(clip)
        watch(player, layer)
        player.play()
    }

    private func watch(_ player: AVPlayer, _ layer: ClipLayer) {
        firstFrame(layer, player)
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak layer] in layer?.isHidden = false }
            .store(in: &watches)
        guard let item = player.currentItem else { return }
        let center = NotificationCenter.default
        center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.stop() }
            .store(in: &watches)
        center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.failed() }
            .store(in: &watches)
        item.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] in if $0 == .failed { self?.failed() } }
            .store(in: &watches)
    }

    private func failed() {
        guard isPlaying else { return }
        stop()
        showFailure()
    }

    private func showFailure(_ error: MacLensError? = nil) {
        let text = error == .diskFull ? MacLensError.diskFull.reason(folder: false) : String(localized: "Unable to Play Video", table: "Playback")
        messages.show(text, for: .seconds(2))
    }

    private func halt() {
        watches = []
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        layer?.player = nil
        zoom.scroller?.attach(clip: nil)
        zoom.isFrozen = false
        player = nil
        layer = nil
    }

    private func leave() {
        session += 1
        waitsForScroller = false
        lookup?.cancel()
        lookup = nil
        var found: MotionClip?
        switch state {
        case .playing(let clip):
            halt()
            found = clip
        case .still(let clip):
            found = clip
        case .none, .unextracted:
            break
        }
        state = .none
        if let found {
            Task { [finder] in await finder.discard(found) }
        }
    }

    private func look(at url: URL, plays: Bool, retried: Bool) {
        let session = session
        lookup = Task { [weak self, finder] in
            let answer: Result<MotionClip?, any Error>
            do {
                answer = .success(try await finder.clip(for: url))
            } catch {
                answer = .failure(error)
            }
            guard let self, self.session == session else {
                if case .success(let clip?) = answer { await finder.discard(clip) }
                return
            }
            self.lookup = nil
            self.answered(answer, for: url, plays: plays, retried: retried)
        }
    }

    private func answered(_ answer: Result<MotionClip?, any Error>, for url: URL, plays: Bool, retried: Bool) {
        switch answer {
        case .success(let clip?):
            state = .still(clip)
            if plays { play() }
        case .success(nil):
            state = .none
            if retried { showFailure() }
        case .failure(let error):
            let failure = error as? MacLensError
            if !retried, failure == .cannotPlay || failure == .diskFull {
                state = .unextracted(url.pathExtension.lowercased() == "livp" ? .livePhoto : .motionPhoto)
            }
            if retried || (failure == .diskFull && badgeKind != nil) { showFailure(failure) }
        }
    }
}
