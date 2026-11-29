import Foundation

nonisolated enum FolderReconcile {
    static func moved(_ url: URL, by renamed: [URL: URL]) -> URL {
        Renames(renamed).map(url)
    }

    static func compose(_ earlier: [URL: URL], then later: [URL: URL]) -> [URL: URL] {
        let renames = Renames(later)
        return later.merging(earlier.mapValues(renames.map)) { _, composed in composed }
    }

    static func index(in listed: [URL], old: [URL], at index: Int, renamed: [URL: URL], afterDelete: FoldersOptions.AfterDelete) -> Int? {
        guard !listed.isEmpty else { return nil }
        guard old.indices.contains(index) else { return 0 }
        var positions: [String: Int] = [:]
        positions.reserveCapacity(listed.count)
        for (position, url) in listed.enumerated() where positions[url.path] == nil {
            positions[url.path] = position
        }
        let renames = Renames(renamed)
        let before = Array((0..<index).reversed())
        let after = Array((index + 1)..<old.count)
        for candidate in [index] + (afterDelete == .previous ? before + after : after + before) {
            if let position = positions[renames.map(old[candidate]).path] { return position }
        }
        return min(index, listed.count - 1)
    }
}

private nonisolated struct Renames {
    private let entries: [(path: String, target: URL)]

    init(_ renamed: [URL: URL]) {
        entries = renamed.map { (path: $0.key.standardizedFileURL.path, target: $0.value) }.sorted { $0.path.count > $1.path.count }
    }

    func map(_ url: URL) -> URL {
        guard !entries.isEmpty else { return url }
        let path = url.path
        for entry in entries {
            if path == entry.path { return entry.target }
            if path.hasPrefix(entry.path + "/") { return entry.target.appending(path: String(path.dropFirst(entry.path.count + 1))) }
        }
        return url
    }
}
