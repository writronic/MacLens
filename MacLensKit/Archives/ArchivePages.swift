import Foundation
import MacLensInterface
import UniformTypeIdentifiers

enum ArchivePages {
    typealias Entry = (path: String, position: Int)

    struct Page: Equatable {
        let path: String
        let position: Int
        let name: String
    }

    static func pages(_ entries: [Entry]) -> [Page] {
        let kept = entries.filter { isPicture(parts($0.path)) }.sorted { $0.position < $1.position }
        let folders = kept.map { parts($0.path).dropLast() }
        var shared = folders.first?.count ?? 0
        for folder in folders {
            shared = min(shared, zip(folders[0], folder).prefix { $0 == $1 }.count)
        }
        var taken = Set<String>()
        return zip(kept, folders).map { entry, folder in
            let file = parts(entry.path).last ?? ""
            let name = (folder.dropFirst(shared) + [file]).joined(separator: " - ")
            return Page(path: entry.path, position: entry.position, name: unique(name, position: entry.position, taken: &taken))
        }
    }

    static func ordered(_ pages: [ArchivePage], by order: FolderOrder, byFolder: Bool) -> [ArchivePage] {
        let names = pages.map { byFolder ? parts($0.entry) : Array(parts($0.entry).suffix(1)) }
        let ascending: [ArchivePage]
        switch order.key {
        case .name, .dateLastOpened:
            ascending = sort(pages, names, keys: [Int](repeating: 0, count: pages.count))
        case .kind:
            let extensions = pages.map { ($0.entry as NSString).pathExtension.lowercased() }
            let kinds = Dictionary(uniqueKeysWithValues: Set(extensions).map { ($0, UTType(filenameExtension: $0)?.localizedDescription ?? "") })
            let ranks = Dictionary(uniqueKeysWithValues: Set(kinds.values).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.enumerated().map { ($0.element, $0.offset) })
            ascending = sort(pages, names, keys: extensions.map { ranks[kinds[$0] ?? ""] ?? 0 })
        case .size:
            ascending = sort(pages, names, keys: pages.map { $0.size ?? 0 })
        case .dateCreated, .dateModified, .dateCaptured:
            ascending = sort(pages, names, keys: pages.map { $0.modified ?? .distantPast })
        case .random:
            ascending = sort(pages, names, keys: names.map { name in
                var hasher = Hasher()
                hasher.combine(order.seed)
                hasher.combine(name)
                return hasher.finalize()
            })
        }
        return order.ascending ? ascending : ascending.reversed()
    }

    private static func sort<Key: Comparable>(_ pages: [ArchivePage], _ names: [[String]], keys: [Key]) -> [ArchivePage] {
        pages.indices.sorted { left, right in
            if keys[left] != keys[right] { return keys[left] < keys[right] }
            let result = FolderLister.compare(names[left], names[right])
            return result == .orderedSame ? pages[left].position < pages[right].position : result == .orderedAscending
        }.map { pages[$0] }
    }

    private static func parts(_ path: String) -> [String] {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init).filter { $0 != "." }
    }

    private static func isPicture(_ parts: [String]) -> Bool {
        guard let file = parts.last, !parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) else { return false }
        return ImageFormats.isImageName(file)
    }

    private static func unique(_ name: String, position: Int, taken: inout Set<String>) -> String {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var count = 1
        while true {
            let suffix = count == 1 ? "" : " \(count)"
            var candidate = "\(stem)\(suffix).\(ext)"
            if candidate.utf8.count > 255 { candidate = "\(position)\(suffix).\(ext)" }
            if taken.insert(candidate.decomposedStringWithCanonicalMapping.lowercased()).inserted { return candidate }
            count += 1
        }
    }
}
