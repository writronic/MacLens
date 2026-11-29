import CoreGraphics
import Foundation
import QuartzCore

nonisolated final class PictureTiles: CATiledLayer {
    let image: CGImage

    init(image: CGImage) {
        self.image = image
        super.init()
        tileSize = CGSize(width: 512, height: 512)
        levelsOfDetail = Int(log2(Double(max(image.width, image.height)))) + 1
        needsDisplayOnBoundsChange = true
        isHidden = true
    }

    override init(layer: Any) {
        image = (layer as! PictureTiles).image
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    override class func fadeDuration() -> CFTimeInterval { 0 }

    override func action(forKey event: String) -> (any CAAction)? { nil }

    override func draw(in context: CGContext) {
        if contentsAreFlipped() {
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
        }
        let across = CGFloat(image.width) / bounds.width
        let down = CGFloat(image.height) / bounds.height
        let clip = context.boundingBoxOfClipPath.intersection(bounds)
        let source = CGRect(x: clip.minX * across, y: (bounds.height - clip.maxY) * down, width: clip.width * across, height: clip.height * down).integral
        guard let part = image.cropping(to: source) else { return }
        context.draw(part, in: CGRect(x: source.minX / across, y: bounds.height - source.maxY / down, width: source.width / across, height: source.height / down))
    }
}
