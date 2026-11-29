import CoreGraphics
import Foundation

enum VideoEngineEventKind: Int {
    case firstFrame = 1
    case time = 2
    case playing = 3
    case paused = 4
    case ended = 5
    case failed = 6
    case tracksChanged = 7
}

enum VideoEngineValue {
    static let trackOff = -1
    static let unknownDuration = -1.0
    static let statisticVideoOutput = "videoOutput"
    static let statisticDisplayedPictures = "displayedPictures"
    static let statisticLostPictures = "lostPictures"
    static let statisticWidth = "width"
    static let statisticHeight = "height"
}

@objc(MacLensVideoEngineAPI1)
protocol VideoEngineAPI: NSObjectProtocol {
    @objc(init)
    init()

    @objc(libraryVersion)
    var libraryVersion: String { get }

    @MainActor
    @objc(makePlayer)
    func makePlayer() -> VideoEnginePlayerAPI

    @MainActor
    @objc(posterOfURL:longestSide:completion:)
    func poster(of url: URL, longestSide: Int, completion: @escaping @MainActor (CGImage?) -> Void)
}

@MainActor
@objc(MacLensVideoEnginePlayerAPI1)
protocol VideoEnginePlayerAPI: NSObjectProtocol {
    @objc(openURL:drawable:)
    func open(_ url: URL, drawable: AnyObject)

    @objc(play)
    func play()

    @objc(pause)
    func pause()

    @objc(seekToSeconds:)
    func seek(toSeconds seconds: Double)

    @objc(setVolumeFraction:)
    func setVolume(fraction: Float)

    @objc(selectAudioTrack:)
    func selectAudio(_ trackID: Int)

    @objc(selectSubtitleTrack:)
    func selectSubtitle(_ trackID: Int)

    @objc(audioTrackIDs)
    var audioTrackIDs: [NSNumber] { get }

    @objc(audioTrackNames)
    var audioTrackNames: [String] { get }

    @objc(selectedAudioTrackID)
    var selectedAudioTrackID: Int { get }

    @objc(subtitleTrackIDs)
    var subtitleTrackIDs: [NSNumber] { get }

    @objc(subtitleTrackNames)
    var subtitleTrackNames: [String] { get }

    @objc(selectedSubtitleTrackID)
    var selectedSubtitleTrackID: Int { get }

    @objc(statistics)
    var statistics: [String: NSNumber] { get }

    @objc(setEventHandler:)
    func setEventHandler(_ handler: @escaping @MainActor (_ kind: Int, _ seconds: Double, _ duration: Double) -> Void)

    @objc(closeWithCompletion:)
    func close(completion: @escaping @MainActor () -> Void)

    @objc(stopNow)
    func stopNow()
}
