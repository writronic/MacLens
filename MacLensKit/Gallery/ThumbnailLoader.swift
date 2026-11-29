import AVFoundation
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import MacLensInterface
import os

public struct ThumbnailLoader: ThumbnailLoading {
    private let engine: VideoPosters

    public init(
        engineChosen: @escaping @Sendable () -> Bool = { false },
        enginePoster: @escaping @Sendable (URL, Int) async throws -> CGImage = { _, _ in throw MacLensError.cannotPlay }
    ) {
        engine = VideoPosters(chosen: engineChosen, poster: enginePoster)
    }

    public func facts(of url: URL) async throws -> FileFacts {
        try await Self.readFacts(url)
    }

    public func thumbnail(of url: URL, fitting box: CGSize, filling: Bool) async throws -> CGImage {
        try await Self.make(url, box: box, filling: filling, engine: engine)
    }

    static func target(_ size: CGSize, box: CGSize, filling: Bool) -> CGSize {
        guard size.width > 0, size.height > 0 else { return box }
        let across = box.width / size.width
        let down = box.height / size.height
        let scale = min(1, filling ? max(across, down) : min(across, down))
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    static func isDataless(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path(percentEncoded: false), &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    @concurrent
    private static func make(_ url: URL, box: CGSize, filling: Bool, engine: VideoPosters) async throws -> CGImage {
        try Task.checkCancellation()
        try ImageLoader.check(url)
        if isDataless(url) { return try await QuickLookPicture.image(url, box: box) }
        if VideoFormats.isVideo(url) { return try await videoFrame(url, box: box, filling: filling, engine: engine) }
        guard let source = try await opened(url), let type = CGImageSourceGetType(source), CGImageSourceGetCount(source) > 0 else {
            let loader = ImageLoader()
            let size = try await loader.preview(url).pixelSize
            let fit = target(size, box: box, filling: filling)
            let side = max(fit.width, fit.height)
            let image = try await loader.load(ImageRequest(url: url, fitting: CGSize(width: side, height: side))).image
            try Task.checkCancellation()
            return image
        }
        let index = ImageLoader.imageIndex(source, type as String, page: 0)
        let fitted = target(ImageLoader.uprightSize(ImageLoader.imageProperties(source, index)), box: box, filling: filling)
        guard let image = ImageLoader.thumbnail(source, index, longSide: Int(max(fitted.width, fitted.height))) else {
            throw MacLensError.damaged
        }
        try Task.checkCancellation()
        return image
    }

    @concurrent
    private static func videoFrame(_ url: URL, box: CGSize, filling: Bool, engine: VideoPosters) async throws -> CGImage {
        let asset = AVURLAsset(url: url)
        let natural = await videoSize(of: asset)
        let fitted = target(natural ?? box, box: box, filling: filling)
        try Task.checkCancellation()
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: max(fitted.width, fitted.height), height: max(fitted.width, fitted.height))
        do {
            let frame = try await generator.image(at: .zero).image
            try Task.checkCancellation()
            return frame
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let side = Int(max(fitted.width, fitted.height)) * (natural == nil && filling ? 2 : 1)
            if let frame = try await engine.picture(of: url, side: side) { return frame }
            return try await QuickLookPicture.image(url, box: box)
        }
    }

    private static func videoSize(of asset: AVURLAsset) async -> CGSize? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let upright = size.applying(transform)
        let rounded = CGSize(width: abs(upright.width).rounded(), height: abs(upright.height).rounded())
        return rounded.width > 0 && rounded.height > 0 ? rounded : nil
    }

    @concurrent
    private static func readFacts(_ url: URL) async throws -> FileFacts {
        try Task.checkCancellation()
        var url = url
        url.removeAllCachedResourceValues()
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotOpen)
        }
        guard FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) else { throw MacLensError.noPermission }
        let size = await pixelSize(url)
        try Task.checkCancellation()
        return FileFacts(
            pixelSize: size,
            byteCount: Int64(values.fileSize ?? 0),
            modified: values.contentModificationDate ?? .distantPast,
            tagColors: FinderTags.colors(of: url)
        )
    }

    private static func pixelSize(_ url: URL) async -> CGSize? {
        if isDataless(url) { return nil }
        if VideoFormats.isVideo(url) { return await videoSize(of: AVURLAsset(url: url)) }
        if url.pathExtension.lowercased() != "livp", ImageLoader.ownFormat(url) != nil {
            return try? await ImageLoader().preview(url).pixelSize
        }
        guard let source = try? await opened(url), let type = CGImageSourceGetType(source) else { return nil }
        let size = ImageLoader.uprightSize(ImageLoader.imageProperties(source, ImageLoader.imageIndex(source, type as String, page: 0)))
        return size.width > 0 && size.height > 0 ? size : nil
    }

    private static func opened(_ url: URL) async throws -> CGImageSource? {
        if url.pathExtension.lowercased() == "livp" {
            return try await LivePhotoPackage.stillData(of: url).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
        }
        return ImageLoader.ownFormat(url) == nil ? CGImageSourceCreateWithURL(url as CFURL, nil) : nil
    }
}

final class TurnLine: Sendable {
    private struct Line {
        var busy = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let line = OSAllocatedUnfairLock(initialState: Line())

    func enter() async {
        await withCheckedContinuation { (turn: CheckedContinuation<Void, Never>) in
            let queued = line.withLock { locked -> Bool in
                guard locked.busy else {
                    locked.busy = true
                    return false
                }
                locked.waiting.append(turn)
                return true
            }
            if !queued { turn.resume() }
        }
    }

    func leave() {
        let next = line.withLock { locked -> CheckedContinuation<Void, Never>? in
            if locked.waiting.isEmpty {
                locked.busy = false
                return nil
            }
            return locked.waiting.removeFirst()
        }
        next?.resume()
    }
}

private final class VideoPosters: Sendable {
    private let chosen: @Sendable () -> Bool
    private let poster: @Sendable (URL, Int) async throws -> CGImage
    private static let line = TurnLine()

    init(chosen: @escaping @Sendable () -> Bool, poster: @escaping @Sendable (URL, Int) async throws -> CGImage) {
        self.chosen = chosen
        self.poster = poster
    }

    func picture(of url: URL, side: Int) async throws -> CGImage? {
        await Self.line.enter()
        defer { Self.line.leave() }
        guard chosen() else { return nil }
        try Task.checkCancellation()
        let picture = try? await poster(url, side)
        try Task.checkCancellation()
        return picture
    }
}
