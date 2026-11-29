import Foundation
import MacLensInterface

@MainActor
final class EnginePlayer: VideoEnginePlaying {
    private static let longestSeek = Double(Int32.max / 1000)

    let events: AsyncStream<VideoPlayerEvent>
    private let continuation: AsyncStream<VideoPlayerEvent>.Continuation
    private let bridge: any VideoEnginePlayerAPI

    init(bridge: any VideoEnginePlayerAPI) {
        (events, continuation) = AsyncStream.makeStream(of: VideoPlayerEvent.self)
        self.bridge = bridge
        bridge.setEventHandler { [weak self] kind, seconds, duration in
            self?.receive(kind, seconds: seconds, duration: duration)
        }
    }

    func open(_ url: URL, in surface: AnyObject) {
        bridge.open(url, drawable: surface)
    }

    func play() {
        bridge.play()
    }

    func pause() {
        bridge.pause()
    }

    func seek(toSeconds seconds: Double) {
        bridge.seek(toSeconds: max(0, min(seconds, Self.longestSeek)))
    }

    func setVolume(_ volume: Float) {
        bridge.setVolume(fraction: volume)
    }

    func selectAudio(_ id: Int?) {
        bridge.selectAudio(id ?? VideoEngineValue.trackOff)
        sendTracks()
    }

    func selectSubtitle(_ id: Int?) {
        bridge.selectSubtitle(id ?? VideoEngineValue.trackOff)
        sendTracks()
    }

    func close() async {
        await withCheckedContinuation { (closed: CheckedContinuation<Void, Never>) in
            bridge.close { closed.resume() }
        }
        continuation.finish()
    }

    func stopNow() {
        bridge.stopNow()
        continuation.finish()
    }

    private func receive(_ kind: Int, seconds: Double, duration: Double) {
        switch VideoEngineEventKind(rawValue: kind) {
        case .firstFrame:
            continuation.yield(.firstFrame)
            sendTracks()
        case .time:
            continuation.yield(.time(seconds: seconds, duration: duration == VideoEngineValue.unknownDuration ? nil : duration))
        case .playing:
            continuation.yield(.playing(true))
        case .paused:
            continuation.yield(.playing(false))
        case .ended:
            continuation.yield(.ended)
        case .failed:
            continuation.yield(.failed)
        case .tracksChanged:
            sendTracks()
        case nil:
            break
        }
    }

    private func sendTracks() {
        continuation.yield(.tracks(
            audio: Self.tracks(ids: bridge.audioTrackIDs, names: bridge.audioTrackNames),
            subtitles: Self.tracks(ids: bridge.subtitleTrackIDs, names: bridge.subtitleTrackNames),
            selectedAudio: Self.selected(bridge.selectedAudioTrackID),
            selectedSubtitle: Self.selected(bridge.selectedSubtitleTrackID)
        ))
    }

    private static func tracks(ids: [NSNumber], names: [String]) -> [VideoTrack] {
        zip(ids, names).map { VideoTrack(id: $0.intValue, name: $1) }
    }

    private static func selected(_ id: Int) -> Int? {
        id == VideoEngineValue.trackOff ? nil : id
    }
}
