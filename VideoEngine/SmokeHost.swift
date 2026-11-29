import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Darwin
import Dispatch
import Foundation
import ObjectiveC
import os

@main
enum SmokeHost {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await Smoke(arguments: Array(CommandLine.arguments.dropFirst())).run()
                print("END \(Smoke.usage()), rc=0")
                exit(0)
            } catch {
                print("FAILED \(error) \(Smoke.usage()), rc=1")
                exit(1)
            }
        }
        app.run()
    }
}

struct SmokeFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

@MainActor
final class Smoke {
    private let arguments: [String]
    private let noScreen: Bool
    private let window = NSWindow(
        contentRect: NSRect(x: 40, y: 40, width: 240, height: 135),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    private var engine: VideoEngineAPI?
    private var teardownFailures = 0

    init(arguments: [String]) {
        self.arguments = arguments
        noScreen = arguments.dropFirst().first == "--no-screen"
    }

    nonisolated static func usage() -> String {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, size) == size else {
            return "threads=? rss=?"
        }
        return "threads=\(info.pti_threadnum) rss=\(info.pti_resident_size / 1_048_576)MB"
    }

    func run() async throws {
        guard let bundlePath = arguments.first, !bundlePath.hasPrefix("--") else {
            throw SmokeFailure("usage: SmokeHost <bundle> [--no-screen] [--clips <file>...] [--features <file>] [--cycles <n> <file>...] [--posters <file>...] [--quit <file>]")
        }
        let engine = try load(bundlePath)
        self.engine = engine
        try Teardown.install(noScreen: noScreen)
        print("LOAD ok version=\(engine.libraryVersion) \(Smoke.usage())")
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()

        let options = Array(arguments.dropFirst())
        switch options.first {
        case nil, "--no-screen":
            try await playOwnMovie()
        case "--clips":
            try await playClips(Array(options.dropFirst()))
        case "--features":
            try await checkFeatures(options.dropFirst().first)
        case "--cycles":
            try await runCycles(Array(options.dropFirst()))
        case "--posters":
            try await printPosters(Array(options.dropFirst()))
        case "--quit":
            try await checkQuit(options.dropFirst().first)
        default:
            throw SmokeFailure("unknown option \(options[0])")
        }
        guard teardownFailures == 0 else {
            throw SmokeFailure("\(teardownFailures) windows tore a player down on the main thread or never released it")
        }
    }

    private func load(_ path: String) throws -> VideoEngineAPI {
        guard let bundle = Bundle(url: URL(fileURLWithPath: path)) else {
            throw SmokeFailure("no bundle at \(path)")
        }
        try bundle.loadAndReturnError()
        if noScreen {
            try Teardown.appendScreenlessOutput()
        }
        guard let principal = bundle.principalClass else {
            throw SmokeFailure("the bundle has no principal class")
        }
        guard principal.conforms(to: VideoEngineAPI.self) else {
            throw SmokeFailure("the principal class does not conform to the engine API")
        }
        guard let engineClass = principal as? VideoEngineAPI.Type else {
            throw SmokeFailure("the principal class does not cast to the engine API")
        }
        return engineClass.init()
    }

    private func requireEngine() throws -> VideoEngineAPI {
        guard let engine else { throw SmokeFailure("no engine") }
        return engine
    }

    private func playOwnMovie() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("maclens-smoke-\(getpid()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeMovie(to: url)
        let session = try open(url)
        defer { session.player?.stopNow() }
        if noScreen, Teardown.counts.withLock({ $0.attached }) == 0 {
            throw SmokeFailure("the engine gave the player no drawable")
        }
        session.player.play()
        do {
            try await session.waitForFirstFrame(seconds: 15)
        } catch {
            throw SmokeFailure("\(error) \(session.line)")
        }
        print("PICTURE \(session.line)")
        try await close(session)
        print("STOP ok \(session.teardownLine)")
    }

    private func open(_ url: URL) throws -> PlaySession {
        let view = NSView(frame: window.contentLayoutRect)
        window.contentView = view
        let player = try requireEngine().makePlayer()
        let session = PlaySession(player: player)
        player.setEventHandler { [weak session] kind, seconds, duration in
            session?.receive(kind: kind, seconds: seconds, duration: duration)
        }
        player.open(url, drawable: view)
        player.setVolume(fraction: 0)
        return session
    }

    private func close(_ session: PlaySession) async throws {
        try await tearDown(session) {
            await withCheckedContinuation { continuation in
                session.player.close { continuation.resume() }
            }
        }
    }

    private func tearDown(_ session: PlaySession, by stop: () async -> Void) async throws {
        let start = ContinuousClock.now
        Teardown.counts.withLock { $0 = Teardown.Counts(watching: true) }
        let pause = MainPause()
        await stop()
        session.closed = start.duration(to: .now)
        session.player = nil
        let releaseDeadline = ContinuousClock.now + .seconds(5)
        while Teardown.counts.withLock({ $0.releases == 0 }), ContinuousClock.now < releaseDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(250))
        let counts = Teardown.counts.withLock { counts in
            counts.watching = false
            return counts
        }
        session.mainTeardown = counts.mainCalls
        session.releases = counts.releases
        session.mainPause = pause.stop()
        if counts.mainCalls > 0 || counts.releases == 0 {
            teardownFailures += 1
        }
    }

    private func playClips(_ paths: [String]) async throws {
        var failed = 0
        for (index, path) in paths.enumerated() {
            let name = URL(fileURLWithPath: path).lastPathComponent
            let session = try open(URL(fileURLWithPath: path))
            let start = ContinuousClock.now
            session.player.play()
            session.player.setVolume(fraction: 0)
            do {
                try await session.waitForFirstFrame(seconds: 15)
                let first = start.duration(to: .now).smokeMilliseconds
                try await Task.sleep(for: .seconds(3))
                session.player.setVolume(fraction: 0)
                let line = session.line
                try await close(session)
                print("[\(index)] \(name) PLAY firstFrame=\(first)ms \(line) stop=\(session.closed.smokeMilliseconds)ms \(session.teardownLine) \(Smoke.usage())")
            } catch {
                failed += 1
                let line = session.line
                try await close(session)
                print("[\(index)] \(name) FAIL \(error) \(line) \(session.teardownLine)")
            }
        }
        if failed > 0 {
            throw SmokeFailure("failed=\(failed)")
        }
        print("CLIPS failed=0")
    }

    private func runCycles(_ arguments: [String]) async throws {
        guard let count = arguments.first.flatMap(Int.init), arguments.count > 1 else {
            throw SmokeFailure("--cycles needs a count and at least one file")
        }
        let files = Array(arguments.dropFirst())
        for cycle in 0..<count {
            let session = try open(URL(fileURLWithPath: files[cycle % files.count]))
            session.player.play()
            session.player.setVolume(fraction: 0)
            try await Task.sleep(for: .seconds(2))
            let line = session.line
            try await close(session)
            print("CYCLE \(cycle) \(line) stop=\(session.closed.smokeMilliseconds)ms \(session.teardownLine) \(Smoke.usage())")
        }
        print("CYCLES \(count) failed=0")
    }

    private func checkFeatures(_ path: String?) async throws {
        guard let path else { throw SmokeFailure("--features needs a file") }
        let url = URL(fileURLWithPath: path)

        let session = try open(url)
        session.player.play()
        session.player.setVolume(fraction: 0)
        try await session.waitForFirstFrame(seconds: 15)
        print("EVENTS kinds=\(session.kinds.sorted()) duration=\(session.duration)")

        try await waitUntil("the subtitle track", seconds: 5) { !session.player.subtitleTrackIDs.isEmpty }
        let subtitle = session.player.subtitleTrackIDs[0].intValue
        session.player.selectSubtitle(subtitle)
        try await waitUntil("the subtitle selection", seconds: 5) { session.player.selectedSubtitleTrackID == subtitle }
        print("SUBTITLE ok ids=\(session.player.subtitleTrackIDs) names=\(session.player.subtitleTrackNames)")
        session.player.selectSubtitle(VideoEngineValue.trackOff)
        print("AUDIO ids=\(session.player.audioTrackIDs) names=\(session.player.audioTrackNames) selected=\(session.player.selectedAudioTrackID)")

        session.player.seek(toSeconds: 8)
        try await waitUntil("the seek", seconds: 5) { abs(session.seconds - 8) < 2 }
        print("SEEK ok seconds=\(session.seconds)")

        session.player.pause()
        try await waitUntil("the pause event", seconds: 5) { session.kinds.contains(VideoEngineEventKind.paused.rawValue) }
        let held = session.seconds
        try await Task.sleep(for: .seconds(1))
        guard abs(session.seconds - held) < 0.5 else { throw SmokeFailure("time ran while paused") }
        print("PAUSE ok seconds=\(held)")
        session.kinds.remove(VideoEngineEventKind.playing.rawValue)
        session.player.play()
        try await waitUntil("the playing event", seconds: 5) { session.kinds.contains(VideoEngineEventKind.playing.rawValue) }
        print("RESUME ok")

        let before = session.displayed
        window.setContentSize(NSSize(width: 360, height: 200))
        session.surface(of: window)
        try await Task.sleep(for: .seconds(1))
        window.setContentSize(NSSize(width: 200, height: 112))
        session.surface(of: window)
        try await Task.sleep(for: .seconds(1))
        guard session.displayed > before else { throw SmokeFailure("no new picture after a resize") }
        print("RESIZE ok displayed \(before) to \(session.displayed)")
        session.player.pause()
        try await waitUntil("the second pause", seconds: 5) { !session.isPlaying }
        try await close(session)
        print("CLOSE-PAUSED ok stop=\(session.closed.smokeMilliseconds)ms \(session.teardownLine)")

        let image = try await poster(of: url)
        print("THUMBNAIL \(image.width)x\(image.height)")

        let toEnd = try open(url)
        toEnd.player.play()
        toEnd.player.setVolume(fraction: 0)
        try await toEnd.waitForFirstFrame(seconds: 15)
        toEnd.player.seek(toSeconds: max(toEnd.duration - 2, 0))
        try await waitUntil("the end event", seconds: 15) { toEnd.kinds.contains(VideoEngineEventKind.ended.rawValue) }
        print("END-EVENT ok seconds=\(toEnd.seconds)")
        toEnd.kinds.remove(VideoEngineEventKind.ended.rawValue)
        toEnd.player.play()
        try await waitUntil("the replay", seconds: 5) { toEnd.seconds < 5 && toEnd.isPlaying }
        print("REPLAY ok seconds=\(toEnd.seconds)")
        toEnd.player.seek(toSeconds: max(toEnd.duration - 1, 0))
        try await waitUntil("the second end event", seconds: 15) { toEnd.kinds.contains(VideoEngineEventKind.ended.rawValue) }
        try await close(toEnd)
        print("CLOSE-ENDED ok stop=\(toEnd.closed.smokeMilliseconds)ms \(toEnd.teardownLine)")

        let junk = FileManager.default.temporaryDirectory.appendingPathComponent("maclens-smoke-\(getpid()).mkv")
        defer { try? FileManager.default.removeItem(at: junk) }
        try Data(repeating: 7, count: 4096).write(to: junk)
        let broken = try open(junk)
        broken.player.play()
        try await waitUntil("the failed event", seconds: 10) { broken.kinds.contains(VideoEngineEventKind.failed.rawValue) }
        try await close(broken)
        print("FAILED-EVENT ok \(broken.teardownLine)")
    }

    private func checkQuit(_ path: String?) async throws {
        guard let path else { throw SmokeFailure("--quit needs a file") }
        let session = try open(URL(fileURLWithPath: path))
        session.player.play()
        session.player.setVolume(fraction: 0)
        try await session.waitForFirstFrame(seconds: 15)
        try await tearDown(session) { session.player.stopNow() }
        print("QUIT stop=\(session.closed.smokeMilliseconds)ms \(session.teardownLine) \(Smoke.usage())")
    }

    private func printPosters(_ paths: [String]) async throws {
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let image = try await poster(of: url)
            let png = url.deletingPathExtension().appendingPathExtension("poster.png")
            guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw SmokeFailure("no PNG of \(url.lastPathComponent)")
            }
            try data.write(to: png)
            print("POSTER \(url.lastPathComponent) \(image.width)x\(image.height)")
        }
    }

    private func poster(of url: URL) async throws -> CGImage {
        let engine = try requireEngine()
        let image: CGImage? = await withCheckedContinuation { continuation in
            engine.poster(of: url, longestSide: 320) { continuation.resume(returning: $0) }
        }
        guard let image else { throw SmokeFailure("no thumbnail of \(url.lastPathComponent)") }
        let hasPicture = image.dataProvider?.data.map { (($0 as Data).contains { $0 != 0 && $0 != 255 }) } ?? false
        guard hasPicture else { throw SmokeFailure("the thumbnail of \(url.lastPathComponent) is blank") }
        return image
    }

    private func waitUntil(_ what: String, seconds: Int, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SmokeFailure("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func writeMovie(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 180,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320,
            kCVPixelBufferHeightKey as String: 180,
        ])
        writer.add(input)
        guard writer.startWriting() else {
            throw SmokeFailure("the movie writer did not start: \(String(describing: writer.error))")
        }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<75 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                  let buffer else {
                throw SmokeFailure("no pixel buffer")
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(frame % 256), CVPixelBufferGetDataSize(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 25)) else {
                throw SmokeFailure("the movie writer refused a frame: \(String(describing: writer.error))")
            }
        }
        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else {
            throw SmokeFailure("the movie did not finish: \(String(describing: writer.error))")
        }
    }
}

@MainActor
final class PlaySession {
    var player: VideoEnginePlayerAPI!
    var kinds: Set<Int> = []
    var seconds = 0.0
    var duration = VideoEngineValue.unknownDuration
    var isPlaying = false
    var closed = Duration.zero
    var mainTeardown = 0
    var mainPause = Duration.zero
    var releases = 0

    init(player: VideoEnginePlayerAPI) {
        self.player = player
    }

    func receive(kind: Int, seconds: Double, duration: Double) {
        kinds.insert(kind)
        self.seconds = seconds
        self.duration = duration
        switch VideoEngineEventKind(rawValue: kind) {
        case .playing:
            isPlaying = true
        case .paused, .ended:
            isPlaying = false
        default:
            break
        }
    }

    var displayed: Int {
        player.statistics[VideoEngineValue.statisticDisplayedPictures]?.intValue ?? 0
    }

    var line: String {
        let stats = player.statistics
        let width = stats[VideoEngineValue.statisticWidth]?.intValue ?? 0
        let height = stats[VideoEngineValue.statisticHeight]?.intValue ?? 0
        let output = stats[VideoEngineValue.statisticVideoOutput]?.boolValue ?? false
        let lost = stats[VideoEngineValue.statisticLostPictures]?.intValue ?? 0
        return "time=\(seconds) size=\(width)x\(height) vout=\(output) displayed=\(displayed) lost=\(lost)"
    }

    var teardownLine: String {
        "mainTeardown=\(mainTeardown) released=\(releases) main=\(mainPause.smokeMilliseconds)ms"
    }

    func surface(of window: NSWindow) {
        window.contentView?.frame = window.contentLayoutRect
    }

    func waitForFirstFrame(seconds limit: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(limit)
        while !kinds.contains(VideoEngineEventKind.firstFrame.rawValue) {
            guard !kinds.contains(VideoEngineEventKind.failed.rawValue) else {
                throw SmokeFailure("the player failed")
            }
            guard ContinuousClock.now < deadline else {
                throw SmokeFailure("timed out waiting for a first frame")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

enum Teardown {
    struct Counts {
        var watching = false
        var mainCalls = 0
        var releases = 0
        var attached = 0
    }

    static let counts = OSAllocatedUnfairLock(initialState: Counts())

    static func appendScreenlessOutput() throws {
        guard let library = NSClassFromString("VLCLibrary") else {
            throw SmokeFailure("the bundle loaded no VLCLibrary class")
        }
        let initWithOptions = try ownMethod(of: library, "initWithOptions:")
        let initSelector = method_getName(initWithOptions)
        let originalInit = unsafeBitCast(
            method_getImplementation(initWithOptions),
            to: (@convention(c) (UnsafeRawPointer, Selector, UnsafeRawPointer?) -> UnsafeRawPointer?).self
        )
        let screenlessInit: @Sendable @convention(block) (UnsafeRawPointer, UnsafeRawPointer?) -> UnsafeRawPointer? = { object, options in
            let given = options.map { Unmanaged<NSArray>.fromOpaque($0).takeUnretainedValue() } ?? NSArray()
            let extended = given.adding("--vout=dummy") as NSArray
            return withExtendedLifetime(extended) {
                originalInit(object, initSelector, UnsafeRawPointer(Unmanaged.passUnretained(extended).toOpaque()))
            }
        }
        method_setImplementation(initWithOptions, imp_implementationWithBlock(screenlessInit))
    }

    static func install(noScreen: Bool) throws {
        guard let player = NSClassFromString("VLCMediaPlayer") else {
            throw SmokeFailure("the bundle loaded no VLCMediaPlayer class")
        }
        let dealloc = try ownMethod(of: player, "dealloc")
        let deallocSelector = method_getName(dealloc)
        let originalDealloc = unsafeBitCast(
            method_getImplementation(dealloc),
            to: (@convention(c) (UnsafeRawPointer, Selector) -> Void).self
        )
        let countedDealloc: @Sendable @convention(block) (UnsafeRawPointer) -> Void = { object in
            note(release: true)
            originalDealloc(object, deallocSelector)
        }
        method_setImplementation(dealloc, imp_implementationWithBlock(countedDealloc))

        let setDrawable = try ownMethod(of: player, "setDrawable:")
        let setDrawableSelector = method_getName(setDrawable)
        let originalSetDrawable = unsafeBitCast(
            method_getImplementation(setDrawable),
            to: (@convention(c) (UnsafeRawPointer, Selector, UnsafeRawPointer?) -> Void).self
        )
        let countedSetDrawable: @Sendable @convention(block) (UnsafeRawPointer, UnsafeRawPointer?) -> Void = { object, drawable in
            note(release: false)
            guard noScreen else {
                originalSetDrawable(object, setDrawableSelector, drawable)
                return
            }
            if drawable != nil {
                counts.withLock { $0.attached += 1 }
            }
        }
        method_setImplementation(setDrawable, imp_implementationWithBlock(countedSetDrawable))
    }

    private static func ownMethod(of type: AnyClass, _ name: String) throws -> Method {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type, selector),
              method != class_getInstanceMethod(class_getSuperclass(type), selector) else {
            throw SmokeFailure("\(NSStringFromClass(type)) has no \(name) of its own")
        }
        return method
    }

    private static func note(release: Bool) {
        let onMain = Thread.isMainThread
        counts.withLock { counts in
            guard counts.watching else { return }
            if onMain {
                counts.mainCalls += 1
            }
            if release {
                counts.releases += 1
            }
        }
    }
}

@MainActor
final class MainPause {
    private let timer = DispatchSource.makeTimerSource(queue: .main)
    private var last = ContinuousClock.now
    private var longest = Duration.zero

    init() {
        timer.schedule(deadline: .now(), repeating: .milliseconds(1), leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.resume()
    }

    func stop() -> Duration {
        tick()
        timer.cancel()
        return longest
    }

    private func tick() {
        let now = ContinuousClock.now
        longest = max(longest, last.duration(to: now))
        last = now
    }
}

extension Duration {
    var smokeMilliseconds: Int {
        Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
