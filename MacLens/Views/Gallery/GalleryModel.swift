import Combine
import CoreGraphics
import Foundation
import MacLensInterface
import os

final class GalleryModel: ObservableObject {
    struct Change: Equatable {
        var indexes: Set<Int> = []
        var sizes = false
    }

    private struct Item {
        var facts: FileFacts?
        var failure: MacLensError?
        var motion: Bool?
        var job: Int?
        var bytes: Int?
        var staleFacts = false
        var staleImage = false
        var staleMotion = false
    }

    private enum Outcome {
        case facts(FileFacts)
        case thumbnail(CGImage, GalleryGeometry.Request)
        case motion(Bool)
        case failed(any Error)
    }

    static let gridSizes: ClosedRange<Double> = 50...250

    @Published private(set) var files: [URL] = []
    @Published var hidesForCrop = false {
        didSet { if !isShown { showContactSheet(false) } }
    }
    @Published var hidesForUntitled = false {
        didSet { if !isShown { showContactSheet(false) } }
    }
    @Published var hidesForSlideshow = false {
        didSet { if !isShown { showContactSheet(false) } }
    }
    @Published private(set) var showsContactSheet = false
    @Published var selection = 0
    let defaults: UserDefaults
    let changes = PassthroughSubject<Change, Never>()

    var isActive = false {
        didSet { if isActive != oldValue { schedule() } }
    }

    var geometry = GalleryGeometry(
        shape: GalleryOptions.stripShape.fallback, side: GalleryOptions.stripItemSize.fallback, axis: .horizontal, scale: 2
    ) {
        didSet { if geometry != oldValue { schedule() } }
    }

    var sidebarWidth: CGFloat?

    var showsBadges = false {
        didSet {
            guard showsBadges != oldValue else { return }
            touched.formUnion(displayed.map(\.path))
            schedule()
        }
    }

    var displayed: Set<URL> = [] {
        didSet {
            guard displayed != oldValue else { return }
            prefetched.subtract(displayed)
            evicted(cache.pin(Set(displayed.map(\.path))))
            schedule()
        }
    }

    var prefetched: Set<URL> = [] {
        didSet {
            prefetched.subtract(displayed)
            if prefetched != oldValue { schedule() }
        }
    }

    private var paths: [String] = []
    private var position: [String: Int] = [:]
    private var items: [String: Item] = [:]
    private var running: [Int: String] = [:]
    private var waiting: Set<String> = []
    private var touched: Set<String> = []
    private var sized = false
    private var index = 0
    private var factsFrom = 0
    private var serial = 0
    private var scheduled = false
    private let cache = ThumbnailCache()
    private let loader: any ThumbnailLoading
    private let finder: any MotionPhotoFinding
    private weak var viewer: ViewerModel?
    private let width: Int
    private var subscriptions: Set<AnyCancellable> = []
    private static let signposter = OSSignposter(subsystem: "com.writronic.maclens", category: "gallery")

    init(viewer: ViewerModel, loader: any ThumbnailLoading, finder: any MotionPhotoFinding, width: Int = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)) {
        self.loader = loader
        self.finder = finder
        self.viewer = viewer
        self.width = width
        defaults = viewer.defaults
        viewer.$files.sink { [weak self] in self?.list($0) }.store(in: &subscriptions)
        viewer.$index.sink { [weak self] in self?.move(to: $0) }.store(in: &subscriptions)
        viewer.resting.filter { $0 }.sink { [weak self] _ in self?.schedule() }.store(in: &subscriptions)
        viewer.$lastFolderChange.dropFirst().compactMap { $0 }.sink { [weak self] in self?.apply($0) }.store(in: &subscriptions)
        viewer.$lastAttributeChange.dropFirst().sink { [weak self] in self?.attributesChanged($0) }.store(in: &subscriptions)
        viewer.$archives
            .map { state -> AnyPublisher<Void, Never> in
                guard let session = state.session else { return Empty().eraseToAnyPublisher() }
                return session.progress.objectWillChange.eraseToAnyPublisher()
            }
            .switchToLatest()
            .sink { [weak self] in self?.arrived() }.store(in: &subscriptions)
        viewer.$opened.dropFirst().sink { [weak self] _ in self?.showContactSheet(false) }.store(in: &subscriptions)
        viewer.$fileActions.map { $0.untitled != nil }.removeDuplicates().sink { [weak self] in self?.hidesForUntitled = $0 }.store(in: &subscriptions)
        viewer.$edit.map(\.isCropping).removeDuplicates().sink { [weak self] in self?.hidesForCrop = $0 }.store(in: &subscriptions)
    }

    var isShown: Bool { !files.isEmpty && !hidesForCrop && !hidesForUntitled && !hidesForSlideshow }

    func showContactSheet(_ on: Bool) {
        let on = on && isShown
        guard on != showsContactSheet else { return }
        if on { selection = min(max(index, 0), files.count - 1) }
        displayed = []
        prefetched = []
        showsContactSheet = on
    }

    func closeContactSheet() -> Bool {
        guard showsContactSheet else { return false }
        showContactSheet(false)
        return true
    }

    func perform(_ action: Action) -> Bool? {
        if action == .contactSheet {
            guard isShown else { return false }
            showContactSheet(!showsContactSheet)
            return true
        }
        guard showsContactSheet else { return nil }
        switch action {
        case .zoomIn: stepItemSize(by: 10)
        case .zoomOut: stepItemSize(by: -10)
        default: return false
        }
        return true
    }

    func stepItemSize(by delta: Double) {
        let option = GalleryOptions.galleryItemSize
        let size = min(max(option.read(defaults).rounded() + delta, Self.gridSizes.lowerBound), Self.gridSizes.upperBound)
        defaults.set(size, forKey: option.key)
    }

    func facts(of url: URL) -> FileFacts? { items[url.path]?.facts }

    func failure(of url: URL) -> MacLensError? { items[url.path]?.failure }

    func hasMotion(_ url: URL) -> Bool {
        guard showsBadges, let item = items[url.path] else { return false }
        return item.failure == nil && item.motion == true
    }

    func thumbnail(of url: URL) -> CGImage? { cache.entry(url.path)?.image }

    func stripImage(of url: URL) -> CGImage? { items[url.path]?.staleImage == true ? nil : thumbnail(of: url) }

    func cellSize(at index: Int) -> CGSize {
        geometry.cell(for: paths.indices.contains(index) ? items[paths[index]]?.facts?.pixelSize : nil)
    }

    nonisolated static func around(_ shown: Int, _ step: Int, _ count: Int) -> Int {
        let offset = step % 2 == 1 ? (step + 1) / 2 : -(step / 2)
        return ((shown + offset) % count + count) % count
    }

    nonisolated static func rank(_ index: Int, from shown: Int, _ count: Int) -> Int {
        let ahead = ((index - shown) % count + count) % count
        let behind = count - ahead
        return ahead == 0 ? 0 : ahead <= behind ? 2 * ahead - 1 : 2 * behind
    }

    private func list(_ listed: [URL]) {
        let selected = paths.indices.contains(selection) ? paths[selection] : nil
        files = listed
        reindex()
        if !paths.isEmpty { selection = selected.flatMap { position[$0] } ?? min(selection, paths.count - 1) }
        if !isShown { showContactSheet(false) }
        for path in Array(items.keys) where position[path] == nil {
            items[path] = nil
            cache.remove(path)
        }
        factsFrom = 0
        schedule()
    }

    private func move(to index: Int) {
        self.index = index
        factsFrom = 0
        schedule()
    }

    private func arrived() {
        factsFrom = 0
        schedule()
    }

    private func waits(_ offset: Int) -> Bool { viewer?.isWaiting(files[offset]) == true }

    private func apply(_ change: FolderChange) {
        guard case .files(let renamed, let modified) = change else { return }
        let written = Set((Array(modified) + renamed.values).map(\.path))
        var kept: [String: Item] = [:]
        var moved: [String: String] = [:]
        for (path, item) in items {
            let target = renamed.isEmpty ? path : FolderReconcile.moved(URL(filePath: path), by: renamed).path
            if target != path {
                kept[target] = item
                kept[target]?.failure = nil
                moved[path] = target
            } else if kept[path] == nil {
                kept[path] = item
                if written.contains(path) {
                    kept[path]?.failure = nil
                    kept[path]?.job = nil
                    kept[path]?.staleFacts = true
                    kept[path]?.staleImage = true
                    kept[path]?.staleMotion = true
                }
            }
        }
        let targets = Set(moved.values)
        let images = moved.compactMap { path, target in cache.remove(path).map { (target, $0) } }
        for path in items.keys where moved[path] == nil && targets.contains(path) {
            cache.remove(path)
        }
        items = kept
        if !renamed.isEmpty {
            for (id, path) in running { running[id] = FolderReconcile.moved(URL(filePath: path), by: renamed).path }
            files = files.map { FolderReconcile.moved($0, by: renamed) }
            reindex()
            displayed = Set(displayed.map { FolderReconcile.moved($0, by: renamed) })
            prefetched = Set(prefetched.map { FolderReconcile.moved($0, by: renamed) })
        }
        for (target, entry) in images { evicted(cache.insert(entry, for: target)) }
        factsFrom = 0
        schedule()
    }

    private func attributesChanged(_ urls: Set<URL>) {
        for path in urls.map(\.path) where items[path] != nil {
            items[path]?.job = nil
            items[path]?.staleFacts = true
        }
        factsFrom = 0
        schedule()
    }

    private func reindex() {
        paths = files.map(\.path)
        position = [:]
        position.reserveCapacity(paths.count)
        for (offset, path) in paths.enumerated() where position[path] == nil {
            position[path] = offset
        }
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        Task { self.pump() }
    }

    private func pump() {
        scheduled = false
        defer { flush() }
        guard isActive, !paths.isEmpty else {
            skipped(waiting)
            waiting = []
            return
        }
        guard viewer?.resting.value != false else { return }
        let count = paths.count
        let shown = min(max(index, 0), count - 1)
        var order: [Int] = []
        var wanted: Set<String> = []
        for group in [displayed, prefetched] {
            let ranked = group.compactMap { position[$0.path] }.sorted { Self.rank($0, from: shown, count) < Self.rank($1, from: shown, count) }
            for offset in ranked where wanted.insert(paths[offset]).inserted { order.append(offset) }
        }
        for step in 0..<min(41, count) {
            let offset = Self.around(shown, step, count)
            if wanted.insert(paths[offset]).inserted { order.append(offset) }
        }
        let pins = Set(displayed.map(\.path))
        var spent = 0
        var pending: Set<String> = []
        for offset in order where !waits(offset) {
            let path = paths[offset]
            guard let item = items[path], item.failure == nil, !item.staleFacts, let facts = item.facts else {
                if needsFacts(path) {
                    if running.count < width { start(offset, nil) } else { pending.insert(path) }
                }
                continue
            }
            let request = geometry.request(for: facts.pixelSize)
            let stored = item.staleImage ? nil : cache.peek(path).flatMap { $0.request.covers(request) ? $0 : nil }
            if !pins.contains(path) {
                spent += stored?.bytes ?? item.bytes ?? Int(request.box.width * request.box.height) * 4
                guard spent <= cache.cap else { continue }
                if stored != nil { _ = cache.entry(path) }
            }
            guard item.job == nil else { continue }
            if stored != nil {
                if showsBadges, item.motion == nil || item.staleMotion {
                    if running.count < width { start(offset, nil, asking: true) } else { pending.insert(path) }
                }
                continue
            }
            if running.count < width { start(offset, request) } else { pending.insert(path) }
        }
        while running.count < width, factsFrom < count {
            let offset = Self.around(shown, factsFrom, count)
            factsFrom += 1
            if needsFacts(paths[offset]), !waits(offset) { start(offset, nil) }
        }
        skipped(waiting.subtracting(wanted))
        waiting = pending
    }

    private func needsFacts(_ path: String) -> Bool {
        guard let item = items[path] else { return true }
        return item.job == nil && (item.staleFacts || (item.facts == nil && item.failure == nil))
    }

    private func start(_ offset: Int, _ request: GalleryGeometry.Request?, asking: Bool = false) {
        serial += 1
        let id = serial
        let url = files[offset]
        running[id] = paths[offset]
        items[paths[offset], default: Item()].job = id
        Self.signposter.emitEvent(asking ? "badge" : request == nil ? "facts" : "thumbnail")
        let loader = loader
        let finder = finder
        Task(priority: .utility) {
            let outcome: Outcome
            do {
                if asking {
                    outcome = .motion(try await Self.hasClip(finder, url))
                } else if let request {
                    outcome = .thumbnail(try await loader.thumbnail(of: url, fitting: request.box, filling: request.filling), request)
                } else {
                    outcome = .facts(try await loader.facts(of: url))
                }
            } catch {
                outcome = .failed(error)
            }
            self.finish(id, outcome, of: url)
        }
    }

    private func finish(_ id: Int, _ outcome: Outcome, of url: URL) {
        guard let path = running.removeValue(forKey: id) else { return }
        schedule()
        guard items[path]?.job == id else { return }
        items[path]?.job = nil
        switch outcome {
        case .facts(let facts):
            if items[path]?.facts?.pixelSize != facts.pixelSize { sized = true }
            items[path]?.facts = facts
            items[path]?.staleFacts = false
        case .thumbnail(let image, let request):
            let entry = ThumbnailCache.Entry(image: image, request: request)
            items[path]?.staleImage = false
            items[path]?.bytes = entry.bytes
            evicted(cache.insert(entry, for: path))
        case .motion(let found):
            items[path]?.motion = found
            items[path]?.staleMotion = false
        case .failed(let error):
            if error is CancellationError || url.path != path {
                factsFrom = 0
                return
            }
            items[path]?.failure = error as? MacLensError ?? .cannotOpen
            if items[path]?.staleFacts == true {
                items[path]?.staleFacts = false
                items[path]?.facts = nil
                sized = true
            }
            if items[path]?.staleImage == true { cache.remove(path) }
        }
        touched.insert(path)
    }

    nonisolated private static func hasClip(_ finder: any MotionPhotoFinding, _ url: URL) async throws -> Bool {
        do {
            guard let clip = try await finder.clip(for: url) else { return false }
            await finder.discard(clip)
            return true
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return false
        }
    }

    private func flush() {
        guard sized || !touched.isEmpty else { return }
        let change = Change(indexes: Set(touched.compactMap { position[$0] }), sizes: sized)
        touched = []
        sized = false
        changes.send(change)
    }

    private func skipped(_ paths: Set<String>) {
        for _ in paths { Self.signposter.emitEvent("skipped") }
    }

    private func evicted(_ paths: [String]) {
        for _ in paths { Self.signposter.emitEvent("evicted") }
    }
}
