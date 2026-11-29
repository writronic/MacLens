import CoreGraphics
import Foundation
import SwiftUI

public struct VideoTrack: Sendable, Equatable, Identifiable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

public enum VideoPlayerEvent: Sendable, Equatable {
    case firstFrame
    case time(seconds: Double, duration: Double?)
    case playing(Bool)
    case ended
    case failed
    case tracks(audio: [VideoTrack], subtitles: [VideoTrack], selectedAudio: Int?, selectedSubtitle: Int?)
}

@MainActor
public protocol VideoEnginePlaying: AnyObject {
    var events: AsyncStream<VideoPlayerEvent> { get }
    func open(_ url: URL, in surface: AnyObject)
    func play()
    func pause()
    func seek(toSeconds seconds: Double)
    func setVolume(_ volume: Float)
    func selectAudio(_ id: Int?)
    func selectSubtitle(_ id: Int?)
    func close() async
    func stopNow()
}

public enum VideoEngineFailure: Sendable, Equatable {
    case offline, notPublished, unreadableManifest, needsNewerMacOS
    case interrupted, diskFull, damagedDownload, notVerified, cannotInstall, cannotLoad, cannotRemove
}

public enum VideoEngineState: Sendable, Equatable {
    case notInstalled
    case readingManifest
    case downloading(received: Int64?, total: Int64?, updating: Bool)
    case installing(updating: Bool)
    case installed(version: String, bytes: Int64, update: String?, needsRestart: String?, upToDate: Bool)
    case damaged
    case failed(VideoEngineFailure, previous: String?)
}

public protocol VideoEngineStoring: Sendable {
    func states() -> AsyncStream<VideoEngineState>
    func download() async
    func cancel() async
    func remove() async
    func checkForUpdate(installing: Bool) async
    func makePlayer() async throws -> any VideoEnginePlaying
    func poster(of url: URL, side: Int) async throws -> CGImage
}

public extension EnvironmentValues {
    @Entry var videoEngine: any VideoEngineStoring = MissingVideoEngine()
}
