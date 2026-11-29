import AppKit
import CoreGraphics
import Dispatch
import Foundation
@preconcurrency import VLCKit

@objc(MacLensVideoEngine)
final class VideoEngine: NSObject, VideoEngineAPI {
    private let library: VLCLibrary

    override init() {
        library = VLCLibrary(options: ["--no-video-title-show"])
        super.init()
    }

    var libraryVersion: String {
        library.version
    }

    @MainActor
    func makePlayer() -> VideoEnginePlayerAPI {
        EnginePlayer(library: library)
    }

    @MainActor
    func poster(of url: URL, longestSide: Int, completion: @escaping @MainActor (CGImage?) -> Void) {
        PosterFetch(longestSide: longestSide, library: library, completion: completion).start(url: url)
    }
}

@MainActor
final class EnginePlayer: NSObject, VideoEnginePlayerAPI, VLCMediaPlayerDelegate {
    nonisolated private static let teardown = DispatchQueue(label: "com.writronic.maclens.engine-stop")
    private var player: VLCMediaPlayer?
    private var surface: AnyObject?
    private var handler: (@MainActor (Int, Double, Double) -> Void)?
    private var firstFrameWatch: Task<Void, Never>?
    private var reportedPlaying = false
    private var pauseRequested = false
    private var finished = false

    init(library: VLCLibrary) {
        let player = VLCMediaPlayer(library: library)
        self.player = player
        super.init()
        player.delegate = self
    }

    func open(_ url: URL, drawable: AnyObject) {
        guard let player else { return }
        surface = drawable
        player.drawable = drawable
        player.media = VLCMedia(url: url)
    }

    func play() {
        guard let player else { return }
        pauseRequested = false
        if finished {
            finished = false
            player.time = VLCTime(int: 0)
        }
        player.play()
        watchForFirstFrame()
    }

    func pause() {
        pauseRequested = true
        player?.pause()
    }

    func seek(toSeconds seconds: Double) {
        player?.time = VLCTime(int: Int32((seconds * 1000).rounded()))
    }

    func setVolume(fraction: Float) {
        player?.audio?.volume = Int32((fraction * 100).rounded())
    }

    func selectAudio(_ trackID: Int) {
        player?.currentAudioTrackIndex = Int32(trackID)
    }

    func selectSubtitle(_ trackID: Int) {
        player?.currentVideoSubTitleIndex = Int32(trackID)
    }

    var audioTrackIDs: [NSNumber] {
        realTracks(ids: player?.audioTrackIndexes, names: player?.audioTrackNames).map(\.id)
    }

    var audioTrackNames: [String] {
        realTracks(ids: player?.audioTrackIndexes, names: player?.audioTrackNames).map(\.name)
    }

    var selectedAudioTrackID: Int {
        player.map { Int($0.currentAudioTrackIndex) } ?? VideoEngineValue.trackOff
    }

    var subtitleTrackIDs: [NSNumber] {
        realTracks(ids: player?.videoSubTitlesIndexes, names: player?.videoSubTitlesNames).map(\.id)
    }

    var subtitleTrackNames: [String] {
        realTracks(ids: player?.videoSubTitlesIndexes, names: player?.videoSubTitlesNames).map(\.name)
    }

    var selectedSubtitleTrackID: Int {
        player.map { Int($0.currentVideoSubTitleIndex) } ?? VideoEngineValue.trackOff
    }

    var statistics: [String: NSNumber] {
        let stats = player?.media?.statistics
        let size = player?.videoSize ?? .zero
        return [
            VideoEngineValue.statisticVideoOutput: NSNumber(value: player?.hasVideoOut ?? false),
            VideoEngineValue.statisticDisplayedPictures: NSNumber(value: stats?.displayedPictures ?? 0),
            VideoEngineValue.statisticLostPictures: NSNumber(value: stats?.lostPictures ?? 0),
            VideoEngineValue.statisticWidth: NSNumber(value: Double(size.width)),
            VideoEngineValue.statisticHeight: NSNumber(value: Double(size.height)),
        ]
    }

    func setEventHandler(_ handler: @escaping @MainActor (Int, Double, Double) -> Void) {
        self.handler = handler
    }

    func close(completion: @escaping @MainActor () -> Void) {
        firstFrameWatch?.cancel()
        handler = nil
        guard let player else {
            surface = nil
            return completion()
        }
        player.delegate = nil
        self.player = nil
        let view = surface as? NSView
        let hasSubviews: @MainActor @Sendable () -> Bool = { [weak view] in view?.subviews.isEmpty == false }
        let deadline = ContinuousClock.now + .seconds(3)
        Self.teardown.async {
            player.stop()
            Self.waitUntilStopped(player, before: deadline)
            while ContinuousClock.now < deadline, DispatchQueue.main.sync(execute: { MainActor.assumeIsolated(hasSubviews) }) {
                Thread.sleep(forTimeInterval: 0.005)
            }
            player.drawable = nil
        }
        Task {
            await withCheckedContinuation { continuation in
                Self.teardown.async { continuation.resume() }
            }
            surface = nil
            completion()
        }
    }

    func stopNow() {
        firstFrameWatch?.cancel()
        handler = nil
        guard let player else { return }
        player.delegate = nil
        player.stop()
        self.player = nil
        let deadline = ContinuousClock.now + .seconds(3)
        Self.teardown.async {
            Self.waitUntilStopped(player, before: deadline)
            player.drawable = nil
        }
    }

    nonisolated private static func waitUntilStopped(_ player: VLCMediaPlayer, before deadline: ContinuousClock.Instant) {
        while player.isPlaying || player.willPlay, ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard let player else { return }
        if player.isPlaying != reportedPlaying {
            reportedPlaying = player.isPlaying
            send(reportedPlaying ? .playing : .paused)
        }
        switch player.state {
        case .error:
            send(.failed)
        case .esAdded:
            send(.tracksChanged)
        case .ended:
            finish()
        case .paused where !pauseRequested:
            finish()
        default:
            break
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        send(.time)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        firstFrameWatch?.cancel()
        send(milliseconds(player?.time) == nil ? .failed : .ended)
    }

    private func send(_ kind: VideoEngineEventKind) {
        let length = milliseconds(player?.media?.length)
        handler?(
            kind.rawValue,
            Double(milliseconds(player?.time) ?? 0) / 1000,
            length.map { Double($0) / 1000 } ?? VideoEngineValue.unknownDuration
        )
    }

    private func milliseconds(_ time: VLCTime?) -> Int? {
        guard let value = time?.value?.intValue, value > 0 else { return nil }
        return value
    }

    private func watchForFirstFrame() {
        firstFrameWatch?.cancel()
        firstFrameWatch = Task {
            while !Task.isCancelled {
                if (player?.media?.statistics.displayedPictures ?? 0) > 0 {
                    send(.firstFrame)
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func realTracks(ids: [Any]?, names: [Any]?) -> [(id: NSNumber, name: String)] {
        zip(ids ?? [], names ?? []).compactMap { id, name in
            guard let id = id as? NSNumber, let name = name as? String, id.intValue != VideoEngineValue.trackOff else {
                return nil
            }
            return (id, name)
        }
    }
}

@MainActor
private final class PosterFetch: NSObject, VLCMediaThumbnailerDelegate, VLCMediaDelegate {
    private let longestSide: Int
    private let library: VLCLibrary
    private let completion: @MainActor (CGImage?) -> Void
    private var media: VLCMedia?
    private var thumbnailer: VLCMediaThumbnailer?
    private var shownSize: CGSize?
    private var cap: Task<Void, Never>?

    init(longestSide: Int, library: VLCLibrary, completion: @escaping @MainActor (CGImage?) -> Void) {
        self.longestSide = longestSide
        self.library = library
        self.completion = completion
    }

    func start(url: URL) {
        let media = VLCMedia(url: url)
        media.delegate = self
        self.media = media
        cap = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled {
                finish(nil)
            }
        }
        if media.parse(options: []) != 0 {
            finish(nil)
        }
    }

    func mediaDidFinishParsing(_ aMedia: VLCMedia) {
        guard media != nil, thumbnailer == nil else { return }
        let thumbnailer = VLCMediaThumbnailer(media: aMedia, delegate: self, andVLCLibrary: library)
        if let size = pictureSize(of: aMedia) {
            let scale = CGFloat(longestSide) / max(size.width, size.height)
            let shown = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            shownSize = shown
            thumbnailer.thumbnailWidth = shown.width
            thumbnailer.thumbnailHeight = shown.height
        }
        self.thumbnailer = thumbnailer
        thumbnailer.fetchThumbnail()
    }

    func mediaThumbnailerDidTimeOut(_ mediaThumbnailer: VLCMediaThumbnailer) {
        finish(nil)
    }

    func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail thumbnail: CGImage) {
        finish(shaped(thumbnail))
    }

    private func shaped(_ image: CGImage) -> CGImage {
        guard let shownSize, image.width != Int(shownSize.width) || image.height != Int(shownSize.height),
              let context = CGContext(
                  data: nil,
                  width: Int(shownSize.width),
                  height: Int(shownSize.height),
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: shownSize))
        return context.makeImage() ?? image
    }

    private func pictureSize(of media: VLCMedia) -> CGSize? {
        for case let track as [String: Any] in media.tracksInformation {
            guard track[VLCMediaTracksInformationType] as? String == VLCMediaTracksInformationTypeVideo,
                  let width = (track[VLCMediaTracksInformationVideoWidth] as? NSNumber)?.doubleValue,
                  let height = (track[VLCMediaTracksInformationVideoHeight] as? NSNumber)?.doubleValue,
                  width > 0, height > 0 else {
                continue
            }
            let sampleWidth = (track[VLCMediaTracksInformationSourceAspectRatio] as? NSNumber)?.doubleValue ?? 0
            let sampleHeight = (track[VLCMediaTracksInformationSourceAspectRatioDenominator] as? NSNumber)?.doubleValue ?? 0
            let shownWidth = sampleWidth > 0 && sampleHeight > 0 ? width * sampleWidth / sampleHeight : width
            let orientation = (track[VLCMediaTracksInformationVideoOrientation] as? NSNumber)?.uintValue ?? 0
            let turned = orientation >= VLCMediaOrientation.leftTop.rawValue
            return turned ? CGSize(width: height, height: shownWidth) : CGSize(width: shownWidth, height: height)
        }
        return nil
    }

    private func finish(_ image: CGImage?) {
        guard media != nil else { return }
        media?.delegate = nil
        media = nil
        thumbnailer = nil
        cap?.cancel()
        completion(image)
    }
}
