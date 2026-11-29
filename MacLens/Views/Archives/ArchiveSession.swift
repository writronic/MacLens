import Combine
import Foundation
import MacLensInterface

@MainActor
final class ArchiveProgress: ObservableObject {
    let total: Int
    @Published private(set) var decided: Int
    @Published private(set) var ended = false

    init(total: Int, decided: Int) {
        self.total = total
        self.decided = decided
    }

    var shows: Bool { !ended && decided < total }

    func decide(_ decided: Int) {
        guard decided != self.decided else { return }
        self.decided = decided
    }

    func end() {
        if !ended { ended = true }
    }
}

@MainActor
final class ArchiveSession {
    struct Wait {
        let target: Int
        let page: URL
        let forward: Bool
        let lastPage: Bool
    }

    private(set) var opened: OpenedArchive
    let progress: ArchiveProgress
    var waiting: Wait?
    var listening: Task<Void, Never>?
    var sorting: Task<Void, Never>?
    var following: AnyCancellable?
    var byFolder: Bool
    private let reader: any ArchiveReading
    private let cache: any ImageCaching
    private let pages: [String: [URL]]
    private let byFile: [URL: ArchivePage]
    private var undecided: Set<URL>
    private var unreadable: Set<URL> = []
    private var lostToFullDisk: Set<URL> = []

    init(_ opened: OpenedArchive, byFolder: Bool, reader: any ArchiveReading, cache: any ImageCaching) {
        self.opened = opened
        self.byFolder = byFolder
        self.reader = reader
        self.cache = cache
        pages = Dictionary(opened.pages.map { ($0.entry, [$0.file]) }, uniquingKeysWith: +)
        byFile = Dictionary(opened.pages.map { ($0.file, $0) }, uniquingKeysWith: { first, _ in first })
        undecided = Set(opened.pages.map(\.file))
        undecided.remove(opened.pages[opened.start].file)
        let total = Set(opened.pages.map(\.file)).count
        progress = ArchiveProgress(total: total, decided: total - undecided.count)
    }

    deinit {
        listening?.cancel()
        sorting?.cancel()
        let files = Set(opened.pages.map(\.file))
        Task { [opened, reader, cache] in
            await reader.close(opened)
            await cache.forget(files)
        }
    }

    var files: [URL] { opened.pages.map(\.file) }

    func index(of entry: String) -> Int? { opened.pages.firstIndex { $0.entry == entry } }

    func page(at file: URL) -> ArchivePage? { byFile[file] }

    func reorder(_ pages: [ArchivePage]) {
        let before = files
        opened = OpenedArchive(archive: opened.archive, folder: opened.folder, pages: pages, start: opened.start, events: opened.events)
        guard let wait = waiting, let from = before.firstIndex(of: wait.page), let to = files.firstIndex(of: wait.page) else { return }
        waiting = Wait(target: to + wait.target - from, page: wait.page, forward: wait.forward, lastPage: wait.lastPage)
    }

    func isUndecided(_ url: URL) -> Bool { undecided.contains(url) }

    func isUnreadable(_ url: URL) -> Bool { unreadable.contains(url) }

    func failure(of url: URL) -> MacLensError { lostToFullDisk.contains(url) ? .diskFull : .damaged }

    func read(_ entry: String) {
        undecided.subtract(pages[entry] ?? [])
        progress.decide(progress.total - undecided.count)
    }

    func failed(_ entry: String) {
        let files = pages[entry] ?? []
        undecided.subtract(files)
        unreadable.formUnion(files)
        progress.decide(progress.total - undecided.count)
    }

    func finished() {
        progress.end()
    }

    func stopped() {
        unreadable.formUnion(undecided)
        undecided.removeAll()
        waiting = nil
        progress.decide(progress.total)
        progress.end()
    }

    func stoppedOnFullDisk() {
        lostToFullDisk = undecided
        stopped()
    }

    func readable(_ requests: [ImageRequest]) -> [ImageRequest] {
        requests.filter { !undecided.contains($0.url) && !unreadable.contains($0.url) }
    }
}
