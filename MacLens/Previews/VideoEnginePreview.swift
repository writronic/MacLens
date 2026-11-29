import CoreGraphics
import Foundation
import MacLensInterface

nonisolated struct PreviewVideoEngine: VideoEngineStoring {
    func states() -> AsyncStream<VideoEngineState> {
        AsyncStream { continuation in
            continuation.yield(.notInstalled)
        }
    }

    func download() async {}

    func cancel() async {}

    func remove() async {}

    func checkForUpdate(installing: Bool) async {}

    func makePlayer() async throws -> any VideoEnginePlaying {
        throw MacLensError.cannotPlay
    }

    func poster(of url: URL, side: Int) async throws -> CGImage {
        throw MacLensError.cannotPlay
    }
}
