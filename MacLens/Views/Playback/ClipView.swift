import AVFoundation
import Foundation
import QuartzCore

nonisolated final class ClipLayer: AVPlayerLayer {
    override init() {
        super.init()
        videoGravity = .resizeAspect
        isHidden = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    override func action(forKey event: String) -> (any CAAction)? { nil }
}
