import CoreGraphics
import Foundation
import MacLensInterface
import os

public final class VideoEngineStore: VideoEngineStoring {
    private struct Book {
        var state: VideoEngineState?
        var resting = VideoEngineState.notInstalled
        var subscribers: [UUID: AsyncStream<VideoEngineState>.Continuation] = [:]
        var job: Task<Void, Never>?
        var bundleLoaded = false
        var loadFailed = false
        var loading: Task<LoadedEngine, any Error>?

        var previous: String? {
            if case .installed(let version, _, _, _, _) = resting { version } else { nil }
        }

        var restartPending: Bool {
            guard case .installed(_, _, _, let needsRestart, _) = resting else { return false }
            return needsRestart != nil
        }

        var standing: VideoEngineState {
            guard loadFailed, case .installed(let version, _, _, _, _) = resting else { return resting }
            return .failed(.cannotLoad, previous: version)
        }

        mutating func publish(_ next: VideoEngineState) {
            state = next
            switch next {
            case .installed: resting = next
            case .notInstalled, .damaged:
                resting = next
                loadFailed = false
            case .readingManifest, .downloading, .installing, .failed: break
            }
            for subscriber in subscribers.values { subscriber.yield(next) }
        }

        mutating func installed(_ record: EngineInstaller.Record) -> VideoEngineState {
            loadFailed = false
            return .installed(version: record.version, bytes: record.bytes, update: nil, needsRestart: bundleLoaded ? record.version : nil, upToDate: false)
        }

        func checked(update: String?, upToDate: Bool) -> VideoEngineState {
            guard !loadFailed, case .installed(let version, let bytes, _, let needsRestart, _) = resting else { return standing }
            return .installed(version: version, bytes: bytes, update: update, needsRestart: needsRestart, upToDate: upToDate)
        }
    }

    private let installer: EngineInstaller
    private let loader: EngineLoader
    private let posterRunning: @Sendable (Bool) -> Void
    private let posterLine = TurnLine()
    private let book = OSAllocatedUnfairLock(initialState: Book())

    public convenience init(
        session: URLSessionConfiguration = .ephemeral,
        folder: URL = URL.applicationSupportDirectory.appending(components: "MacLens", "VideoEngine", directoryHint: .isDirectory),
        posterRunning: @escaping @Sendable (Bool) -> Void = { _ in }
    ) {
        self.init(installer: EngineInstaller(configuration: session, folder: folder), posterRunning: posterRunning)
    }

    init(installer: EngineInstaller, loader: EngineLoader = EngineLoader(), posterRunning: @escaping @Sendable (Bool) -> Void = { _ in }) {
        self.installer = installer
        self.loader = loader
        self.posterRunning = posterRunning
    }

    public func states() -> AsyncStream<VideoEngineState> {
        let (stream, continuation) = AsyncStream.makeStream(of: VideoEngineState.self)
        let id = UUID()
        continuation.onTermination = { [book] _ in book.withLock { $0.subscribers[id] = nil } }
        let known = book.withLock { locked in
            locked.subscribers[id] = continuation
            if let state = locked.state { continuation.yield(state) }
            return locked.state != nil
        }
        if !known {
            Task { [self] in await readOnce() }
        }
        return stream
    }

    public func download() async {
        await run(announcesReading: true) { [installer, book] in
            let manifest = try await installer.readManifest()
            let updating = book.withLock { $0.previous != nil }
            let record = try await installer.install(manifest, updating: updating) { next in book.withLock { $0.publish(next) } }
            return book.withLock { $0.installed(record) }
        }
    }

    public func cancel() async {
        let job = book.withLock { $0.job }
        job?.cancel()
        await job?.value
    }

    public func remove() async {
        await cancel()
        await run { [installer] in
            try await installer.removeAll()
            return .notInstalled
        }
    }

    public func checkForUpdate(installing: Bool) async {
        await readOnce()
        guard book.withLock({ $0.previous != nil }) else { return }
        await run { [installer, book] in
            let manifest = try await installer.readManifest()
            guard let current = await installer.record() else { return .damaged }
            guard manifest.build > current.build else { return book.withLock { $0.checked(update: nil, upToDate: !installing) } }
            guard installing else { return book.withLock { $0.checked(update: manifest.version, upToDate: false) } }
            let record = try await installer.install(manifest, updating: true) { next in book.withLock { $0.publish(next) } }
            return book.withLock { $0.installed(record) }
        }
    }

    public func makePlayer() async throws -> any VideoEnginePlaying {
        let engine = try await installedEngine()
        return await MainActor.run { EnginePlayer(bridge: engine.api.makePlayer()) }
    }

    @concurrent
    public func poster(of url: URL, side: Int) async throws -> CGImage {
        await posterLine.enter()
        defer { posterLine.leave() }
        try Task.checkCancellation()
        posterRunning(true)
        defer { posterRunning(false) }
        let engine = try await installedEngine()
        guard let picture = await Self.picture(of: url, side: side, from: engine) else { throw MacLensError.cannotPlay }
        return picture
    }

    @MainActor
    private static func picture(of url: URL, side: Int, from engine: LoadedEngine) async -> CGImage? {
        await withCheckedContinuation { (found: CheckedContinuation<CGImage?, Never>) in
            engine.api.poster(of: url, longestSide: side) { found.resume(returning: $0) }
        }
    }

    private func installedEngine() async throws -> LoadedEngine {
        await readOnce()
        guard book.withLock({ $0.previous != nil }) else { throw MacLensError.cannotPlay }
        return try await loadedEngine()
    }

    func noteBundleLoaded() {
        book.withLock { $0.bundleLoaded = true }
    }

    private func loadedEngine() async throws -> LoadedEngine {
        let bundle = installer.folder.appending(component: EngineInstaller.bundleName, directoryHint: .isDirectory)
        let loading = book.withLock { locked -> Task<LoadedEngine, any Error> in
            if let running = locked.loading { return running }
            let started = Task { [loader] in try await loader.engine(at: bundle) }
            locked.loading = started
            return started
        }
        do {
            let engine = try await loading.value
            noteBundleLoaded()
            let cleared = book.withLock { locked -> Bool in
                guard locked.loadFailed else { return false }
                locked.loadFailed = false
                if case .failed(.cannotLoad, _) = locked.state, locked.job == nil { locked.publish(locked.resting) }
                return true
            }
            if cleared { await installer.setLoadFailed(false) }
            return engine
        } catch {
            let notVerified = error as? EngineStop == EngineStop(.notVerified)
            let idle = book.withLock { locked -> Bool in
                guard locked.loading == loading else { return false }
                locked.loading = nil
                if notVerified {
                    locked.publish(.damaged)
                    return locked.job == nil
                }
                if locked.restartPending { return false }
                locked.loadFailed = true
                locked.bundleLoaded = true
                guard locked.job == nil else { return false }
                locked.publish(.failed(.cannotLoad, previous: locked.previous))
                return true
            }
            if idle {
                if notVerified {
                    await installer.forgetRecord()
                } else {
                    await installer.setLoadFailed(true)
                }
            }
            throw MacLensError.cannotPlay
        }
    }

    private func readOnce() async {
        guard book.withLock({ $0.state == nil }) else { return }
        let installed = await installer.restingState()
        let failed = await installer.loadFailed()
        book.withLock { locked in
            guard locked.state == nil else { return }
            locked.resting = installed
            locked.loadFailed = failed
            locked.publish(locked.standing)
        }
    }

    private func run(announcesReading: Bool = false, _ work: @escaping @Sendable () async throws -> VideoEngineState) async {
        await readOnce()
        let job = book.withLock { locked -> Task<Void, Never>? in
            guard locked.job == nil else { return nil }
            if announcesReading, locked.previous == nil { locked.publish(.readingManifest) }
            let job = Task { [book, installer] in
                let outcome: VideoEngineState?
                do {
                    outcome = try await work()
                } catch let stop as EngineStop where !Task.isCancelled {
                    outcome = .failed(stop.failure, previous: book.withLock { $0.previous })
                } catch {
                    outcome = nil
                }
                let marks = book.withLock { locked -> Bool in
                    locked.job = nil
                    locked.publish(outcome ?? locked.standing)
                    return locked.loadFailed
                }
                if marks { await installer.setLoadFailed(true) }
            }
            locked.job = job
            return job
        }
        await job?.value
    }
}
