import AppKit
import Combine
import CoreGraphics
import Foundation
import MacLensInterface
import QuartzCore

@MainActor
final class AnimationModel: ObservableObject {
    enum Phase { case idle, playing, paused, finished }

    typealias Tick = @MainActor (CFTimeInterval) -> Void
    typealias Ticks = @MainActor (NSView, @escaping Tick) -> AnyObject?
    typealias Display = @MainActor (CGImage, ImageRequest) -> Void

    @Published private(set) var phase = Phase.idle
    private(set) var reading: Task<Void, Never>?
    private(set) var decoding: Task<Void, Never>?
    weak var view: NSView? {
        didSet {
            if view != nil, phase == .idle, animation != nil { begin() }
        }
    }
    private let reader: any AnimationReading
    private let display: Display
    private let ticks: Ticks
    private let now: @MainActor () -> ContinuousClock.Instant
    private var followed: (request: ImageRequest, image: CGImage, isComplete: Bool)?
    private var session = 0
    private var animation: (any AnimatedPicture)?
    private var request: ImageRequest?
    private var ends: [Int64] = []
    private var last = 0
    private var origin = ContinuousClock.now
    private var held = Duration.zero
    private var link: AnyObject?
    private var wanted = 0
    private var ready: (step: Int, image: CGImage)?

    init(
        reader: any AnimationReading, display: @escaping Display, ticks: @escaping Ticks = Availability.frameTicks,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.reader = reader
        self.display = display
        self.ticks = ticks
        self.now = now
    }

    func follow(_ content: ViewerModel.Content) {
        guard case .picture(let decoded, let request) = content else {
            followed = nil
            return halt()
        }
        let old = followed
        let same = old.map { $0.request.url == request.url && $0.request.page == request.page } ?? false
        guard decoded.isComplete else {
            guard !same else { return }
            followed = (request, decoded.image, false)
            return halt()
        }
        followed = (request, decoded.image, true)
        if let old, same, old.isComplete, request != old.request || decoded.image === old.image { return }
        halt()
        let session = session
        reading = Task { [weak self, reader] in
            let animation = try? await reader.animation(at: request.url)
            guard let self, self.session == session, let animation else { return }
            self.play(animation, for: request)
        }
    }

    func perform(_ action: Action, repeated: Bool) -> Bool? {
        guard action == .playPause, phase != .idle else { return nil }
        if !repeated { toggle() }
        return true
    }

    private func toggle() {
        switch phase {
        case .playing:
            held = now() - origin
            link = nil
            phase = .paused
        case .paused:
            guard startTicks() else { return }
            origin = now() - held
            phase = .playing
        case .finished:
            guard startTicks() else { return }
            origin = now()
            phase = .playing
            decode(0)
        case .idle:
            break
        }
    }

    private func play(_ animation: any AnimatedPicture, for request: ImageRequest) {
        let delays = animation.timeline.delays.map(Self.nanoseconds)
        guard delays.count > 1, delays.allSatisfy({ $0 > 0 }) else { return }
        self.animation = animation
        self.request = request
        ends = delays.reduce(into: [Int64]()) { $0.append(($0.last ?? 0) + $1) }
        last = animation.timeline.plays.map { max(1, $0) * delays.count - 1 } ?? Int.max
        begin()
    }

    private func begin() {
        guard view != nil else { return }
        guard startTicks() else { return halt() }
        origin = now()
        phase = .playing
        wanted = 1
        decode(1)
    }

    private func startTicks() -> Bool {
        guard let view, let made = ticks(view, { [weak self] _ in self?.tick() }) else { return false }
        link = made
        return true
    }

    private func tick() {
        guard phase == .playing, let request else { return }
        let target = step(at: now() - origin)
        if let frame = ready, frame.step <= target {
            ready = nil
            display(frame.image, request)
        }
        guard ready == nil, decoding == nil else { return }
        let next = max(wanted, min(target + 1, last))
        if next <= last { return decode(next) }
        link = nil
        phase = .finished
    }

    private func step(at elapsed: Duration) -> Int {
        guard let total = ends.last else { return 0 }
        let time = max(0, Self.nanoseconds(elapsed))
        let within = time % total
        let index = ends.firstIndex { $0 > within } ?? ends.count - 1
        return min(Int(time / total) * ends.count + index, last)
    }

    private func decode(_ step: Int) {
        guard let animation else { return }
        wanted = step + 1
        let session = session
        decoding = Task { [weak self] in
            let image = try? await animation.frame(at: step % animation.timeline.delays.count)
            guard let self, self.session == session else { return }
            decoding = nil
            if let image { ready = (step, image) }
        }
    }

    private func halt() {
        session += 1
        reading?.cancel()
        reading = nil
        decoding?.cancel()
        decoding = nil
        link = nil
        animation = nil
        request = nil
        ready = nil
        phase = .idle
    }

    private static func nanoseconds(_ duration: Duration) -> Int64 {
        let parts = duration.components
        return parts.seconds * 1_000_000_000 + parts.attoseconds / 1_000_000_000
    }
}
