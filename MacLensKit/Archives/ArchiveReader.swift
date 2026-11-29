import Darwin
import Foundation
import MacLensInterface

public struct ArchiveReader: ArchiveReading {
    public static let archives = FileManager.default.temporaryDirectory
        .appending(path: "com.writronic.maclens/Archives", directoryHint: .isDirectory)

    static let run = "\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"

    private static let passSize = 10

    private let root: URL
    private let reads = Reads()
    private let hold: (@Sendable () async -> Void)?
    private let limits: ArchiveFile.Limits

    public init(root: URL = ArchiveReader.archives) {
        self.init(root: root, hold: nil)
    }

    init(root: URL, hold: (@Sendable () async -> Void)?, limits: ArchiveFile.Limits = ArchiveFile.Limits()) {
        self.root = root
        self.hold = hold
        self.limits = limits
    }

    var runFolder: URL {
        root.appending(path: Self.run, directoryHint: .isDirectory)
    }

    public func isArchive(_ url: URL) -> Bool {
        ArchiveFormats.extensions.contains(url.pathExtension.lowercased())
    }

    public func open(_ archive: URL, at entry: String?, password: String?, order: FolderOrder, byFolder: Bool) async throws -> OpenedArchive {
        let folder = runFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        func attempt(_ password: String?) async throws -> OpenedArchive {
            try await Self.open(
                archive, at: entry, password: password, order: order, byFolder: byFolder, folder: folder, reads: reads, hold: hold, limits: limits
            )
        }
        let other = password.flatMap(Self.otherForm)
        do {
            return try await attempt(password)
        } catch MacLensError.wrongPassword where other != nil {
            return try await attempt(other)
        }
    }

    private static func otherForm(of password: String) -> String? {
        let composed = password.precomposedStringWithCanonicalMapping
        let other = composed.utf8.elementsEqual(password.utf8) ? password.decomposedStringWithCanonicalMapping : composed
        return other.utf8.elementsEqual(password.utf8) ? nil : other
    }

    public func ordered(_ pages: [ArchivePage], order: FolderOrder, byFolder: Bool) -> [ArchivePage] {
        ArchivePages.ordered(pages, by: order, byFolder: byFolder)
    }

    public func neighbour(of archive: URL, forward: Bool, subfolders: Bool, order: FolderOrder) async throws -> URL? {
        try await Self.neighbour(of: archive, forward: forward, subfolders: subfolders, order: order, ceiling: nil)
    }

    public func close(_ archive: OpenedArchive) async {
        guard let task = await reads.remove(archive.folder) else { return }
        task.cancel()
        await task.value
        await Self.remove(archive.folder)
    }

    public func sweep() async {
        await Self.sweep(root)
    }

    public func closeAll() async {
        let tasks = await reads.removeAll()
        tasks.forEach { $0.cancel() }
        for task in tasks { await task.value }
        await Self.remove(runFolder)
    }

    static func readingOrder(from start: Int, count: Int) -> [Int] {
        [start] + (1..<max(count, 1)).flatMap { [start + $0, start - $0] }.filter { (0..<count).contains($0) }
    }

    @concurrent
    private static func open(
        _ archive: URL, at entry: String?, password: String?, order: FolderOrder, byFolder: Bool,
        folder: URL, reads: Reads, hold: (@Sendable () async -> Void)?, limits: ArchiveFile.Limits
    ) async throws -> OpenedArchive {
        let file = ArchiveFile(archive, password: password, limits: limits)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let listing = try file.list()
            let regular = (listing.entries + [listing.broken].compactMap { $0 }).filter(\.isRegular)
            let found = ArchivePages.pages(regular.map { ($0.path, $0.position) })
            guard !found.isEmpty else { throw MacLensError.emptyArchive }
            let facts = Dictionary(uniqueKeysWithValues: regular.map { ($0.position, $0) })
            if password == nil, listing.takesPassword, found.contains(where: { facts[$0.position]?.isEncrypted == true }) {
                throw MacLensError.passwordRequired
            }
            let pages = ArchivePages.ordered(
                found.map {
                    ArchivePage(
                        entry: $0.path, position: $0.position, file: folder.appending(component: $0.name),
                        modified: facts[$0.position]?.modified, size: facts[$0.position]?.size
                    )
                },
                by: order, byFolder: byFolder
            )
            let wanted = entry.flatMap { entry in pages.firstIndex { $0.entry == entry } } ?? 0
            let (events, sink) = AsyncStream.makeStream(of: ArchiveEvent.self)
            let (started, starter) = AsyncThrowingStream.makeStream(of: Int.self)
            let task = Task(priority: .utility) {
                await Self.read(file, pages, from: wanted, listing: listing, opened: starter, events: sink, hold: hold)
            }
            sink.onTermination = { _ in task.cancel() }
            await reads.add(folder, task)
            do {
                var iterator = started.makeAsyncIterator()
                let start = try await iterator.next()
                try Task.checkCancellation()
                guard let start else { throw MacLensError.damagedArchive }
                return OpenedArchive(archive: archive, folder: folder, pages: pages, start: start, events: events)
            } catch {
                if let task = await reads.remove(folder) {
                    task.cancel()
                    await task.value
                }
                throw error
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw mapped(error)
        }
    }

    @concurrent
    private static func read(
        _ file: ArchiveFile, _ pages: [ArchivePage], from start: Int, listing: ArchiveFile.Listing,
        opened: AsyncThrowingStream<Int, any Error>.Continuation, events: AsyncStream<ArchiveEvent>.Continuation,
        hold: (@Sendable () async -> Void)?
    ) async {
        let seekable = listing.isSeekable
        var reading = Reading(pages: pages, start: start, opened: opened, events: events)
        let order = seekable ? readingOrder(from: start, count: pages.count) : Array(pages.indices)
        var rank = [Int](repeating: 0, count: pages.count)
        for (place, page) in order.enumerated() { rank[page] = place }
        let byPosition = Dictionary(uniqueKeysWithValues: pages.indices.map { (pages[$0].position, $0) })
        var end = ArchiveEvent.finished
        var passes = 0
        while !reading.failed {
            let left = order.filter { reading.results[$0] == nil }
            guard !left.isEmpty else { break }
            let rising = passes < 2 ? 0 : zip(left, left.dropFirst()).prefix { pages[$0].position < pages[$1].position }.count + 1
            let pass = seekable ? Array(left.prefix(passes == 0 ? 1 : max(passSize, rising))) : left
            passes += 1
            if reading.isStarted, let hold { await hold() }
            guard !Task.isCancelled else {
                end = .stopped
                break
            }
            let decided = reading.decided
            var undecided = 0
            do {
                let files = pass.filter { pages[$0].position != listing.broken?.position }.map { (pages[$0].position, pages[$0].file) }
                try file.read(Dictionary(uniqueKeysWithValues: files), identity: listing.identity) { entry, result in
                    guard let page = byPosition[entry.position] else { return }
                    reading.record(page, result.map { _ in }, flush: !seekable)
                    guard seekable else { return }
                    while undecided < pass.count, reading.results[pass[undecided]] != nil { undecided += 1 }
                    reading.flush(by: rank, below: undecided < pass.count ? rank[pass[undecided]] : order.count)
                }
                for page in pass where reading.results[page] == nil {
                    reading.record(page, .failure(.unreadableEntry), flush: !seekable)
                }
            } catch {
                if error as? ArchiveFailure == .noSpace {
                    reading.failOpening(.diskFull)
                    end = .diskFull
                } else if error is CancellationError || !seekable || reading.decided == decided {
                    end = .stopped
                }
            }
            if seekable { reading.flush(by: rank) }
            if end != .finished { break }
        }
        reading.end(end)
    }

    @concurrent
    private static func remove(_ folder: URL) async {
        try? FileManager.default.removeItem(at: folder)
    }

    @concurrent
    private static func sweep(_ root: URL) async {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for item in items where item.lastPathComponent != run && !isRunning(item.lastPathComponent) {
            try? FileManager.default.removeItem(at: item)
        }
    }

    private static func isRunning(_ name: String) -> Bool {
        guard let pid = name.split(separator: "-").first.flatMap({ pid_t($0) }), pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    private static func mapped(_ error: any Error) -> any Error {
        if error is CancellationError || error is MacLensError { return error }
        if let failure = error as? ArchiveFailure { return MacLensError(locked: failure) ?? .damagedArchive }
        return MacLensError(mapping: error, otherwise: .damagedArchive)
    }
}

private actor Reads {
    private var running: [URL: Task<Void, Never>] = [:]

    func add(_ folder: URL, _ task: Task<Void, Never>) {
        running[folder] = task
    }

    func remove(_ folder: URL) -> Task<Void, Never>? {
        running.removeValue(forKey: folder)
    }

    func removeAll() -> [Task<Void, Never>] {
        defer { running.removeAll() }
        return Array(running.values)
    }
}

private struct Reading {
    let pages: [ArchivePage]
    var start: Int
    var opened: AsyncThrowingStream<Int, any Error>.Continuation?
    let events: AsyncStream<ArchiveEvent>.Continuation
    var results: [Result<Void, ArchiveFailure>?]
    var decided = 0
    var failed = false
    private var tried = 0
    private var waiting: [Int] = []

    init(pages: [ArchivePage], start: Int, opened: AsyncThrowingStream<Int, any Error>.Continuation, events: AsyncStream<ArchiveEvent>.Continuation) {
        self.pages = pages
        self.start = start
        self.opened = opened
        self.events = events
        results = Array(repeating: nil, count: pages.count)
    }

    var isStarted: Bool {
        opened == nil && !failed
    }

    mutating func record(_ page: Int, _ result: Result<Void, ArchiveFailure>, flush now: Bool) {
        guard results[page] == nil else { return }
        results[page] = result
        decided += 1
        waiting.append(page)
        settle()
        if now { flush(by: nil) }
    }

    mutating func flush(by rank: [Int]?, below bound: Int = .max) {
        guard isStarted else { return }
        if let rank { waiting.sort { rank[$0] < rank[$1] } }
        let ready = rank.map { rank in waiting.prefix { rank[$0] < bound }.count } ?? waiting.count
        for page in waiting.prefix(ready) where page != start {
            let entry = pages[page].entry
            switch results[page] {
            case .success?: events.yield(.read(entry))
            case .failure(.noSpace)?: break
            default: events.yield(.unreadable(entry))
            }
        }
        waiting.removeFirst(ready)
    }

    mutating func failOpening(_ error: MacLensError) {
        if let opened { fail(opened, error) }
    }

    func end(_ event: ArchiveEvent) {
        opened?.finish(throwing: Task.isCancelled ? CancellationError() : MacLensError.damagedArchive)
        if isStarted { events.yield(event) }
        events.finish()
    }

    private mutating func settle() {
        while let opened, let result = results[start] {
            guard case .failure(let failure) = result else {
                self.opened = nil
                opened.yield(start)
                opened.finish()
                return
            }
            tried += 1
            if let locked = MacLensError(locked: failure) {
                fail(opened, locked)
            } else if tried == pages.count {
                fail(opened, .damagedArchive)
            } else {
                start = (start + 1) % pages.count
            }
        }
    }

    private mutating func fail(_ opened: AsyncThrowingStream<Int, any Error>.Continuation, _ error: MacLensError) {
        self.opened = nil
        failed = true
        opened.finish(throwing: error)
    }
}

extension MacLensError {
    init?(locked failure: ArchiveFailure) {
        switch failure {
        case .passwordRequired: self = .passwordRequired
        case .wrongPassword: self = .wrongPassword
        case .unsupportedEncryption: self = .unsupportedEncryption
        case .noSpace: self = .diskFull
        case .damaged, .unreadableEntry, .brokenStream: return nil
        }
    }
}
