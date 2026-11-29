import CoreGraphics
import Foundation
import MacLensInterface
import os

public actor ImageCache: ImageCaching {
    public struct Limits: Equatable, Sendable {
        public let memory: Int
        public let biggestFile: Int?
        public let biggestSide: Int?

        public init(memory: Int, biggestFile: Int? = nil, biggestSide: Int? = nil) {
            self.memory = memory
            self.biggestFile = biggestFile
            self.biggestSide = biggestSide
        }
    }

    private struct Decode {
        let id: UUID
        let task: Task<DecodedImage, any Error>
        var waiters = 0
    }

    private struct Stamp: Equatable, Sendable {
        let date: Date
        let size: Int
    }

    private static let signposter = OSSignposter(subsystem: "com.writronic.maclens", category: "viewer")

    private let loader: any ImageLoading
    private let limit: Int
    private let stops: @Sendable (ImageRequest) -> Bool
    private var limits: Limits
    private var wanted: [(viewer: ViewerID, requests: [ImageRequest])] = []
    private var released: Set<ViewerID> = []
    private let kept = OSAllocatedUnfairLock(initialState: [ImageRequest: (picture: DecodedImage, stamp: Stamp?)]())
    private var remembered: [ImageRequest] = []
    private var unchecked: Set<ImageRequest> = []
    private var tried: Set<ImageRequest> = []
    private var skipped: Set<ImageRequest> = []
    private var failures: [ImageRequest: any Error] = [:]
    private var previews: [URL: ImagePreview] = [:]
    private var inFlight: [ImageRequest: Decode] = [:]
    private var running = 0
    private var forgets = 0

    public init(
        loader: any ImageLoading, concurrentNeighbours: Int = max(1, ProcessInfo.processInfo.activeProcessorCount - 2),
        stops: @escaping @Sendable (ImageRequest) -> Bool = ImageLoader.stops,
        limits: Limits = Limits(memory: ImageCache.memoryBudget(physicalMemory: ProcessInfo.processInfo.physicalMemory))
    ) {
        self.loader = loader
        limit = concurrentNeighbours
        self.stops = stops
        self.limits = limits
    }

    public func set(_ limits: Limits) {
        guard limits != self.limits else { return }
        self.limits = limits
        skipped = []
        trim()
        pump()
    }

    public static func memoryBudget(physicalMemory: UInt64) -> Int {
        Int(min(physicalMemory / 16, 1 << 30))
    }

    public func preview(_ url: URL) async throws -> ImagePreview {
        if let preview = previews[url] { return preview }
        let mark = forgets
        let preview = try await loader.preview(url)
        if mark == forgets, !Task.isCancelled, union.contains(where: { $0.url == url }) { previews[url] = preview }
        return preview
    }

    public nonisolated func keptImage(for request: ImageRequest) -> DecodedImage? {
        kept.withLock { $0[request]?.picture }
    }

    public func load(_ request: ImageRequest) async throws -> DecodedImage {
        if unchecked.contains(request) { await recheck([request]) }
        if let image = keptImage(for: request) { return image }
        if let error = failures[request] { throw error }
        let decode = start(request, counted: false)
        inFlight[request]?.waiters += 1
        return try await withTaskCancellationHandler {
            try await decode.task.value
        } onCancel: {
            Task { await self.leave(request, decode: decode.id) }
        }
    }

    private func leave(_ request: ImageRequest, decode id: UUID) {
        guard inFlight[request]?.id == id else { return }
        inFlight[request]?.waiters -= 1
        stopIfPassed(request)
    }

    private func stopIfPassed(_ request: ImageRequest) {
        guard let decode = inFlight[request], decode.waiters == 0, stops(request), !union.contains(request) else { return }
        decode.task.cancel()
        inFlight[request] = nil
    }

    public func keep(_ requests: [ImageRequest], for viewer: ViewerID) async {
        guard !released.contains(viewer) else { return }
        update(requests, for: viewer, remembering: true)
        let doubtful = requests.filter { unchecked.contains($0) }
        if !doubtful.isEmpty { Task { await recheck(doubtful) } }
    }

    private func recheck(_ requests: [ImageRequest]) async {
        for request in requests where unchecked.contains(request) {
            guard let held = kept.withLock({ $0[request] }) else { continue }
            let now = await Self.stamp(request.url)
            let current: CGImage? = kept.withLock { $0[request]?.picture.image }
            guard unchecked.contains(request), current === held.picture.image else { continue }
            if let now, now == held.stamp {
                if !remembered.contains(request) { unchecked.remove(request) }
                continue
            }
            kept.withLock { _ = $0.removeValue(forKey: request) }
            unchecked.remove(request)
            remembered.removeAll { $0 == request }
            tried.remove(request)
        }
        pump()
    }

    public func release(_ viewer: ViewerID) async {
        released.insert(viewer)
        update([], for: viewer, remembering: false)
    }

    private func update(_ requests: [ImageRequest], for viewer: ViewerID, remembering: Bool) {
        let before = union
        wanted.removeAll { $0.viewer == viewer }
        if !requests.isEmpty { wanted.insert((viewer, requests), at: 0) }
        let keeping = Set(union)
        let urls = Set(keeping.map(\.url))
        remembered.removeAll { keeping.contains($0) }
        if remembering {
            for request in before.reversed() where request.fitting != nil && !keeping.contains(request) && !remembered.contains(request) && keptImage(for: request) != nil {
                remembered.append(request)
                unchecked.insert(request)
            }
        } else if wanted.isEmpty {
            remembered = []
        }
        let staying = keeping.union(remembered)
        kept.withLock { images in images = images.filter { staying.contains($0.key) } }
        trim()
        unchecked.formIntersection(staying)
        tried.formIntersection(keeping)
        skipped.formIntersection(keeping)
        failures = failures.filter { keeping.contains($0.key) }
        previews = previews.filter { urls.contains($0.key) }
        for request in inFlight.keys { stopIfPassed(request) }
        pump()
    }

    public func forget(_ urls: Set<URL>) async {
        kept.withLock { images in images = images.filter { !urls.contains($0.key.url) } }
        remembered.removeAll { urls.contains($0.url) }
        unchecked = unchecked.filter { !urls.contains($0.url) }
        tried = tried.filter { !urls.contains($0.url) }
        skipped = skipped.filter { !urls.contains($0.url) }
        failures = failures.filter { !urls.contains($0.key.url) }
        previews = previews.filter { !urls.contains($0.key) }
        inFlight = inFlight.filter { !urls.contains($0.key.url) }
        forgets += 1
        pump()
    }

    private var union: [ImageRequest] {
        wanted.flatMap(\.requests)
    }

    private func pump() {
        for request in union where running < limit && !tried.contains(request) && !skipped.contains(request) && inFlight[request] == nil && keptImage(for: request) == nil {
            _ = start(request, counted: true)
        }
    }

    private func trim() {
        let images = kept.withLock { $0 }
        var bytes = images.values.reduce(0) { $0 + $1.picture.image.bytesPerRow * $1.picture.image.height }
        var dropped: Set<ImageRequest> = []
        while bytes > limits.memory, !remembered.isEmpty {
            let oldest = remembered.removeFirst()
            dropped.insert(oldest)
            bytes -= images[oldest].map { $0.picture.image.bytesPerRow * $0.picture.image.height } ?? 0
        }
        guard !dropped.isEmpty else { return }
        let gone = dropped
        kept.withLock { images in images = images.filter { !gone.contains($0.key) } }
    }

    private func start(_ request: ImageRequest, counted: Bool) -> Decode {
        if let decode = inFlight[request] { return decode }
        let id = UUID()
        if counted { running += 1 }
        let task = Task {
            if counted, limits.biggestFile != nil || limits.biggestSide != nil, await skips(request, decode: id) { throw CancellationError() }
            let interval = Self.signposter.beginInterval("Decode", id: Self.signposter.makeSignpostID(), "neighbour \(counted)")
            defer { Self.signposter.endInterval("Decode", interval) }
            async let stamp = Self.stamp(request.url)
            do {
                let image = try await loader.load(request)
                land(request, id: id, counted: counted, image: image, stamp: await stamp)
                return image
            } catch {
                land(request, id: id, counted: counted, image: nil, error: error)
                throw error
            }
        }
        let decode = Decode(id: id, task: task)
        inFlight[request] = decode
        return decode
    }

    private func skips(_ request: ImageRequest, decode id: UUID) async -> Bool {
        let checked = limits
        var over = false
        if let biggest = checked.biggestFile, let size = await Self.stamp(request.url)?.size { over = size > biggest }
        if !over, let biggest = checked.biggestSide, let read = try? await preview(request.url) {
            over = max(read.pixelSize.width, read.pixelSize.height) > CGFloat(biggest)
        }
        guard over, limits == checked, let decode = inFlight[request], decode.id == id, decode.waiters == 0 else { return false }
        running -= 1
        inFlight[request] = nil
        if union.contains(request) { skipped.insert(request) }
        pump()
        return true
    }

    @concurrent private static func stamp(_ url: URL) async -> Stamp? {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = values.contentModificationDate, let size = values.fileSize else { return nil }
        return Stamp(date: date, size: size)
    }

    private func land(_ request: ImageRequest, id: UUID, counted: Bool, image: DecodedImage?, stamp: Stamp? = nil, error: (any Error)? = nil) {
        if counted { running -= 1 }
        if inFlight[request]?.id == id {
            inFlight[request] = nil
            if union.contains(request) {
                tried.insert(request)
                if let image, image.isComplete {
                    kept.withLock { $0[request] = (image, stamp) }
                    unchecked.remove(request)
                    trim()
                }
                failures[request] = error
            }
        }
        pump()
    }
}
