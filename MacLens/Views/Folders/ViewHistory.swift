import Foundation

nonisolated struct ViewHistory: Equatable, Sendable {
    nonisolated struct Entry: Equatable, Sendable {
        var url: URL
        var untitled: String?
        var page: String?
        var identity: Data?
    }

    static let limit = 100
    static let untitledLimit = 10

    private(set) var entries: [Entry] = []
    private(set) var cursor = -1

    var canGoBack: Bool { cursor > 0 }

    var canGoForward: Bool { cursor + 1 < entries.count }

    var untitled: String? { entries.indices.contains(cursor) ? entries[cursor].untitled : nil }

    mutating func record(_ url: URL, untitled: String? = nil, page: String? = nil) {
        let entry = Entry(url: url, untitled: untitled, page: page, identity: Self.identity(of: url))
        if entries.indices.contains(cursor), Self.same(entries[cursor], entry) { return }
        entries.removeSubrange((cursor + 1)...)
        entries.append(entry)
        let titled = entries.indices.filter { entries[$0].untitled != nil }
        if titled.count > Self.untitledLimit { entries.remove(at: titled[0]) }
        if entries.count > Self.limit { entries.removeFirst() }
        cursor = entries.count - 1
    }

    mutating func settle(_ url: URL, page: String) {
        guard entries.indices.contains(cursor) else { return }
        entries[cursor] = Entry(url: url, page: page, identity: Self.identity(of: url))
    }

    mutating func back(exists: (URL) async -> Bool) async -> URL? {
        guard canGoBack else { return nil }
        let current = entries[cursor]
        var position = cursor - 1
        while position >= 0 {
            if !Self.same(entries[position], current), await exists(entries[position].url) { break }
            position -= 1
        }
        entries.removeSubrange((position + 1)..<cursor)
        cursor = max(position, 0)
        return position >= 0 ? entries[cursor].url : nil
    }

    mutating func forward(exists: (URL) async -> Bool) async -> URL? {
        guard canGoForward else { return nil }
        let current = entries[cursor]
        var position = cursor + 1
        while position < entries.count {
            if !Self.same(entries[position], current), await exists(entries[position].url) { break }
            position += 1
        }
        let found = position < entries.count
        entries.removeSubrange((cursor + 1)..<position)
        if found { cursor += 1 }
        return found ? entries[cursor].url : nil
    }

    mutating func rename(_ renamed: [URL: URL]) {
        guard !renamed.isEmpty else { return }
        let table = Dictionary(renamed.map { ($0.key.standardizedFileURL.path, $0.value) }) { _, last in last }
        var merged: [Entry] = []
        var moved = cursor
        for (position, entry) in entries.enumerated() {
            let shifted = entry.untitled == nil ? Entry(url: Self.moved(entry.url, by: table), page: entry.page, identity: entry.identity) : entry
            if !(merged.last.map { Self.same($0, shifted) } ?? false) { merged.append(shifted) }
            if position == cursor { moved = merged.count - 1 }
        }
        entries = merged
        cursor = moved
    }

    private static func same(_ left: Entry, _ right: Entry) -> Bool {
        left.page == right.page && (same(left.url, right.url) || left.identity != nil && left.identity == right.identity)
    }

    private static func identity(of url: URL) -> Data? {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? Data
    }

    private static func same(_ left: URL, _ right: URL) -> Bool {
        left.standardizedFileURL.path == right.standardizedFileURL.path
    }

    private static func moved(_ url: URL, by table: [String: URL]) -> URL {
        var tail: [String] = []
        var current = url.standardizedFileURL
        while true {
            if let target = table[current.path] { return tail.reversed().reduce(target) { $0.appending(component: $1) } }
            guard current.path != "/" else { return url }
            tail.append(current.lastPathComponent)
            current.deleteLastPathComponent()
        }
    }
}
