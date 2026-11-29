import CoreGraphics

final class ThumbnailCache {
    struct Entry {
        let image: CGImage
        let request: GalleryGeometry.Request

        var bytes: Int { image.bytesPerRow * image.height }
    }

    private final class Node {
        let key: String
        let entry: Entry
        weak var older: Node?
        var newer: Node?

        init(key: String, entry: Entry) {
            self.key = key
            self.entry = entry
        }
    }

    let cap: Int
    private(set) var bytes = 0
    private var nodes: [String: Node] = [:]
    private var pinned: [String: Entry] = [:]
    private var pins: Set<String> = []
    private var oldest: Node?
    private weak var newest: Node?

    init(cap: Int = 268_435_456) {
        self.cap = cap
    }

    func entry(_ key: String) -> Entry? {
        if let entry = pinned[key] { return entry }
        guard let node = nodes[key] else { return nil }
        unlink(node)
        link(node)
        return node.entry
    }

    func peek(_ key: String) -> Entry? {
        pinned[key] ?? nodes[key]?.entry
    }

    @discardableResult
    func insert(_ entry: Entry, for key: String) -> [String] {
        remove(key)
        if pins.contains(key) {
            pinned[key] = entry
            return []
        }
        add(entry, for: key)
        return trim()
    }

    @discardableResult
    func remove(_ key: String) -> Entry? {
        if let entry = pinned.removeValue(forKey: key) { return entry }
        guard let node = nodes.removeValue(forKey: key) else { return nil }
        unlink(node)
        bytes -= node.entry.bytes
        return node.entry
    }

    @discardableResult
    func pin(_ keys: Set<String>) -> [String] {
        let freed = pins.subtracting(keys)
        let held = keys.subtracting(pins)
        pins = keys
        for key in held {
            if let entry = remove(key) { pinned[key] = entry }
        }
        for key in freed {
            if let entry = pinned.removeValue(forKey: key) { add(entry, for: key) }
        }
        return trim()
    }

    private func add(_ entry: Entry, for key: String) {
        let node = Node(key: key, entry: entry)
        nodes[key] = node
        link(node)
        bytes += entry.bytes
    }

    private func trim() -> [String] {
        var evicted: [String] = []
        while bytes > cap, let node = oldest {
            nodes[node.key] = nil
            unlink(node)
            bytes -= node.entry.bytes
            evicted.append(node.key)
        }
        return evicted
    }

    private func link(_ node: Node) {
        node.older = newest
        node.newer = nil
        if let newest { newest.newer = node } else { oldest = node }
        newest = node
    }

    private func unlink(_ node: Node) {
        if let older = node.older { older.newer = node.newer } else { oldest = node.newer }
        if let newer = node.newer { newer.older = node.older } else { newest = node.older }
        node.older = nil
        node.newer = nil
    }
}
