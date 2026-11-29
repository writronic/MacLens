import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import VisionKit

@MainActor
final class LiveTextModel {
    typealias Analyze = @MainActor (CGImage, CGImagePropertyOrientation) async throws -> ImageAnalysis
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let settle = Duration.milliseconds(250)
    private static let analyzer = ImageAnalyzer()

    let isSupported: Bool
    private let analyze: Analyze
    private let sleep: Sleep
    private(set) var running: Task<Void, Never>?
    private(set) var started = 0
    private(set) var analysis: ImageAnalysis?
    private var shown: (url: URL, page: Int, image: CGImage, orientation: Orientation)?
    var landed: @MainActor (ImageAnalysis?) -> Void = { _ in }

    init(
        isSupported: Bool = ImageAnalyzer.isSupported,
        analyze: @escaping Analyze = LiveTextModel.analyzeOnTheMac,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.isSupported = isSupported
        self.analyze = analyze
        self.sleep = sleep
    }

    nonisolated static var analysisTypes: ImageAnalyzer.AnalysisTypes { .text.union(ImageAnalyzer.AnalysisTypes(rawValue: 4)) }

    static func analyzeOnTheMac(_ image: CGImage, _ orientation: CGImagePropertyOrientation) async throws -> ImageAnalysis {
        try await analyzer.analyze(image, orientation: orientation, configuration: ImageAnalyzer.Configuration(analysisTypes))
    }

    func show(_ decoded: DecodedImage, for request: ImageRequest, turned orientation: Orientation) {
        if let shown, shown.url == request.url, shown.page == request.page, shown.image === decoded.image, shown.orientation == orientation { return }
        shown = (request.url, request.page, decoded.image, orientation)
        stop()
        guard isSupported, decoded.isComplete else { return }
        let image = decoded.image
        let turned = Self.imageOrientation(of: orientation)
        running = Task { [weak self, sleep] in
            guard (try? await sleep(Self.settle)) != nil, let self, !Task.isCancelled else { return }
            self.started += 1
            let analysis = try? await self.analyze(image, turned)
            guard !Task.isCancelled else { return }
            self.running = nil
            self.analysis = analysis
            self.landed(analysis)
        }
    }

    func stop() {
        running?.cancel()
        running = nil
        guard analysis != nil else { return }
        analysis = nil
        landed(nil)
    }

    func forget() {
        stop()
        shown = nil
    }

    static func imageOrientation(of orientation: Orientation) -> CGImagePropertyOrientation {
        let upright: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let mirrored: [CGImagePropertyOrientation] = [.upMirrored, .leftMirrored, .downMirrored, .rightMirrored]
        return (orientation.flipped ? mirrored : upright)[orientation.turns]
    }

    static func firstPicture(in canvas: CGRect, share: CGFloat, turned orientation: Orientation) -> CGRect {
        let start = orientation.screenPoint(ofPicturePoint: .zero)
        let end = orientation.screenPoint(ofPicturePoint: CGPoint(x: share, y: 1))
        return CGRect(
            x: canvas.minX + min(start.x, end.x) * canvas.width, y: canvas.minY + min(start.y, end.y) * canvas.height,
            width: abs(end.x - start.x) * canvas.width, height: abs(end.y - start.y) * canvas.height
        )
    }

    static func contentsRect(canvas: CGRect, in overlay: CGSize) -> CGRect {
        guard overlay.width > 0, overlay.height > 0 else { return .zero }
        let left = CentringClipView.onPixel(canvas.minX, 1), right = CentringClipView.onPixel(canvas.maxX, 1)
        let bottom = CentringClipView.onPixel(canvas.minY, 1), top = CentringClipView.onPixel(canvas.maxY, 1)
        return CGRect(x: left / overlay.width, y: (overlay.height - top) / overlay.height, width: (right - left) / overlay.width, height: (top - bottom) / overlay.height)
    }
}
