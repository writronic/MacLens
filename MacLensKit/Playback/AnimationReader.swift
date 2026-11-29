import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface

public struct AnimationReader: AnimationReading {
    public init() {}

    public func animation(at url: URL) async throws -> (any AnimatedPicture)? {
        try await Self.read(url)
    }

    @concurrent
    private static func read(_ url: URL) async throws -> (any AnimatedPicture)? {
        try ImageLoader.check(url)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw MacLensError.cannotOpen }
        guard let type = CGImageSourceGetType(source) else { throw MacLensError.unsupportedFormat }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw MacLensError.damaged }
        guard count > 1, let keys = keys(type as String) else { return nil }
        let container = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any])?[keys.dictionary] as? [CFString: Any] ?? [:]
        let first = ImageLoader.imageProperties(source, 0)
        let width = container[keys.width] as? Int ?? first[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = container[keys.height] as? Int ?? first[kCGImagePropertyPixelHeight] as? Int ?? 0
        try RasterPicture.checked(width: width, height: height)
        let delays = (0..<count).map { index in
            delay((ImageLoader.imageProperties(source, index)[keys.dictionary] as? [CFString: Any])?[keys.delay] as? Double)
        }
        let loops = container[keys.loops] as? Int ?? 1
        let timeline = AnimationTimeline(delays: delays, plays: loops == 0 ? nil : loops)
        return AnimatedFile(source: source, timeline: timeline, longSide: max(width, height))
    }

    private typealias Keys = (dictionary: CFString, delay: CFString, loops: CFString, width: CFString, height: CFString)

    private static func keys(_ type: String) -> Keys? {
        switch type {
        case "com.compuserve.gif":
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFLoopCount,
             kCGImagePropertyGIFCanvasPixelWidth, kCGImagePropertyGIFCanvasPixelHeight)
        case "public.png":
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGLoopCount,
             kCGImagePropertyAPNGCanvasPixelWidth, kCGImagePropertyAPNGCanvasPixelHeight)
        case "org.webmproject.webp":
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPLoopCount,
             kCGImagePropertyWebPCanvasPixelWidth, kCGImagePropertyWebPCanvasPixelHeight)
        case "public.heics":
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSLoopCount,
             kCGImagePropertyHEICSCanvasPixelWidth, kCGImagePropertyHEICSCanvasPixelHeight)
        case "public.avis":
            (kCGImagePropertyAVISDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSLoopCount,
             kCGImagePropertyHEICSCanvasPixelWidth, kCGImagePropertyHEICSCanvasPixelHeight)
        default:
            nil
        }
    }

    private static func delay(_ seconds: Double?) -> Duration {
        guard let seconds, seconds.isFinite else { return .milliseconds(100) }
        let micro = Int((min(max(seconds, 0), 86_400) * 1_000_000).rounded())
        return micro > 10_000 ? .microseconds(micro) : .milliseconds(100)
    }
}

actor AnimatedFile: AnimatedPicture {
    nonisolated let timeline: AnimationTimeline
    private let source: CGImageSource
    private let longSide: Int

    init(source: sending CGImageSource, timeline: AnimationTimeline, longSide: Int) {
        self.source = source
        self.timeline = timeline
        self.longSide = longSide
    }

    func frame(at index: Int) async throws -> CGImage {
        guard timeline.delays.indices.contains(index),
              let image = ImageLoader.thumbnail(source, index, longSide: longSide) else { throw MacLensError.cannotOpen }
        return image
    }
}
