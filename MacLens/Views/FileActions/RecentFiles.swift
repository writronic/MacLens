import Foundation

nonisolated struct RecentFiles: Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var url: URL
        var pinned: Bool
        var page: String?
        var shown: Bool?
    }

    static let pinLimit = 5
    static let recentLimit = 50

    private(set) var entries: [Entry]

    init(entries: [Entry] = []) {
        self.entries = Self.settled(entries)
    }

    init(json: String?) {
        let decoded = json.flatMap { try? JSONDecoder().decode([Entry].self, from: Data($0.utf8)) }
        self.init(entries: decoded ?? [])
    }

    var json: String { String(decoding: (try? JSONEncoder().encode(entries)) ?? Data(), as: UTF8.self) }
    var pinned: [Entry] { entries.filter(\.pinned) }
    var recents: [Entry] { entries.filter { !$0.pinned } }
    var isEmpty: Bool { entries.isEmpty }
    var lastShown: Entry? { entries.first { $0.shown == true } }

    func isPinned(_ url: URL) -> Bool { index(of: url).map { entries[$0].pinned } ?? false }

    func page(of url: URL) -> String? { index(of: url).flatMap { entries[$0].page } }

    @discardableResult
    mutating func setPage(_ page: String, of url: URL) -> Bool {
        guard let at = index(of: url), entries[at].page != page else { return false }
        entries[at].page = page
        return true
    }

    @discardableResult
    mutating func markShown(_ url: URL) -> Bool {
        guard let at = index(of: url), entries[at].shown != true else { return false }
        for each in entries.indices { entries[each].shown = nil }
        entries[at].shown = true
        return true
    }

    func neighbor(of url: URL?, forward: Bool) -> URL? {
        guard let url, let at = index(of: url) else { return forward ? entries.first?.url : entries.last?.url }
        let next = forward ? at + 1 : at - 1
        return entries.indices.contains(next) ? entries[next].url : nil
    }

    @discardableResult
    mutating func record(_ url: URL) -> Bool {
        let first = pinCount
        if let at = index(of: url) {
            guard !entries[at].pinned, at != first else { return false }
            entries.insert(entries.remove(at: at), at: first)
        } else {
            entries.insert(Entry(url: Self.key(url), pinned: false), at: first)
            trim()
        }
        return true
    }

    @discardableResult
    mutating func pin(_ url: URL) -> Bool {
        if let at = index(of: url), entries[at].pinned { return false }
        let old = index(of: url).map { entries.remove(at: $0) }
        if pinCount == Self.pinLimit {
            var oldest = entries.removeFirst()
            oldest.pinned = false
            entries.insert(oldest, at: pinCount)
        }
        entries.insert(Entry(url: Self.key(url), pinned: true, page: old?.page, shown: old?.shown), at: pinCount)
        trim()
        return true
    }

    @discardableResult
    mutating func unpin(_ url: URL) -> Bool {
        guard let at = index(of: url), entries[at].pinned else { return false }
        var entry = entries.remove(at: at)
        entry.pinned = false
        entries.insert(entry, at: pinCount)
        return true
    }

    @discardableResult
    mutating func remove(_ url: URL) -> Bool {
        guard let at = index(of: url) else { return false }
        entries.remove(at: at)
        return true
    }

    @discardableResult
    mutating func clear() -> Bool {
        let kept = pinned
        guard kept.count != entries.count else { return false }
        entries = kept
        return true
    }

    @discardableResult
    mutating func rename(_ renamed: [URL: URL]) -> Bool {
        let moved = entries.map { Entry(url: FolderReconcile.moved($0.url, by: renamed), pinned: $0.pinned, page: $0.page, shown: $0.shown) }
        let next = Self.settled(moved)
        guard next != entries else { return false }
        entries = next
        return true
    }

    private var pinCount: Int { entries.count { $0.pinned } }

    private func index(of url: URL) -> Int? {
        let path = url.standardizedFileURL.path
        return entries.firstIndex { $0.url.path == path }
    }

    private mutating func trim() {
        let extra = entries.count - pinCount - Self.recentLimit
        if extra > 0 { entries.removeLast(extra) }
    }

    private static func key(_ url: URL) -> URL { url.standardizedFileURL }

    private static func settled(_ list: [Entry]) -> [Entry] {
        var seen: [String: Int] = [:]
        var merged: [Entry] = []
        for entry in list {
            let url = key(entry.url)
            if let at = seen[url.path] {
                merged[at].pinned = merged[at].pinned || entry.pinned
                merged[at].page = merged[at].page ?? entry.page
                merged[at].shown = merged[at].shown ?? entry.shown
            } else {
                seen[url.path] = merged.count
                merged.append(Entry(url: url, pinned: entry.pinned, page: entry.page, shown: entry.shown))
            }
        }
        return merged.filter(\.pinned) + merged.filter { !$0.pinned }
    }
}
