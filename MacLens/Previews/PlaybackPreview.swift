import Foundation
import MacLensInterface

nonisolated struct PreviewAnimationReader: AnimationReading {
    func animation(at url: URL) async throws -> (any AnimatedPicture)? {
        nil
    }
}

nonisolated struct PreviewMotionPhotoFinder: MotionPhotoFinding {
    func clip(for picture: URL) async throws -> MotionClip? {
        nil
    }

    func discard(_ clip: MotionClip) async {}
}
