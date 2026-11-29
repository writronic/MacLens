import Foundation

nonisolated struct FavoriteFolders: Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var url: URL
        var slot: Int
    }

    static let slots = 1...10

    private(set) var entries: [Entry]

    init(entries: [Entry] = []) {
        self.entries = Self.settled(entries)
    }

    init(json: String?) {
        let decoded = json.flatMap { try? JSONDecoder().decode([Entry].self, from: Data($0.utf8)) }
        self.init(entries: decoded ?? [])
    }

    var json: String { String(decoding: (try? JSONEncoder().encode(entries)) ?? Data(), as: UTF8.self) }
    var isFull: Bool { entries.count == Self.slots.count }

    func slot(of folder: URL) -> Int? {
        let path = Self.path(folder)
        return entries.first { Self.path($0.url) == path }?.slot
    }

    func folder(in slot: Int) -> URL? { entries.first { $0.slot == slot }?.url }

    @discardableResult
    mutating func add(_ folder: URL) -> Int? {
        if let slot = slot(of: folder) { return slot }
        guard let free = Self.slots.first(where: { slot in !entries.contains { $0.slot == slot } }) else { return nil }
        entries.append(Entry(url: folder.standardizedFileURL, slot: free))
        entries.sort { $0.slot < $1.slot }
        return free
    }

    @discardableResult
    mutating func remove(slot: Int) -> Bool {
        guard let at = entries.firstIndex(where: { $0.slot == slot }) else { return false }
        entries.remove(at: at)
        return true
    }

    private static func path(_ url: URL) -> String { url.standardizedFileURL.path }

    private static func settled(_ stored: [Entry]) -> [Entry] {
        var seen = Set<String>()
        var placed: [Int: URL] = [:]
        var loose: [URL] = []
        for entry in stored where seen.insert(path(entry.url)).inserted {
            if slots.contains(entry.slot), placed[entry.slot] == nil {
                placed[entry.slot] = entry.url
            } else {
                loose.append(entry.url)
            }
        }
        for url in loose {
            guard let free = slots.first(where: { placed[$0] == nil }) else { break }
            placed[free] = url
        }
        return placed.sorted { $0.key < $1.key }.map { Entry(url: $0.value.standardizedFileURL, slot: $0.key) }
    }
}
