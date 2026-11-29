import Foundation
import MacLensInterface

extension FolderLister {
    static func isItem(_ url: URL) -> Bool {
        ImageFormats.isImage(url) || VideoFormats.isListedVideo(url)
    }

    @concurrent
    static func next(after folder: URL, subfolders: Bool, ceiling: URL?, holds: @Sendable (URL) -> Bool) async throws -> URL? {
        try Task.checkCancellation()
        let ceiling = ceiling ?? volume(of: folder)
        if subfolders, let child = try children(of: folder).first(where: { try counts($0, subfolders: true, holds: holds) }) {
            return child
        }
        var current = folder
        while let parent = parent(of: current, below: ceiling) {
            try Task.checkCancellation()
            let name = current.lastPathComponent
            for sibling in try children(of: parent) where name.localizedStandardCompare(sibling.lastPathComponent) == .orderedAscending {
                if try counts(sibling, subfolders: subfolders, holds: holds) { return sibling }
            }
            current = parent
        }
        return nil
    }

    @concurrent
    static func previous(before folder: URL, subfolders: Bool, ceiling: URL?, holds: @Sendable (URL) -> Bool) async throws -> URL? {
        try Task.checkCancellation()
        let ceiling = ceiling ?? volume(of: folder)
        var current = folder
        while let parent = parent(of: current, below: ceiling) {
            try Task.checkCancellation()
            let name = current.lastPathComponent
            for sibling in try children(of: parent).reversed() where sibling.lastPathComponent.localizedStandardCompare(name) == .orderedAscending {
                if let last = try last(in: sibling, subfolders: subfolders, holds: holds) { return last }
            }
            if try counts(parent, subfolders: subfolders, holds: holds) { return parent }
            current = parent
        }
        return nil
    }

    private static func volume(of folder: URL) -> URL {
        (try? folder.resourceValues(forKeys: [.volumeURLKey]))?.volume ?? URL(filePath: "/")
    }

    private static func parent(of folder: URL, below ceiling: URL) -> URL? {
        let parent = folder.deletingLastPathComponent()
        guard canonical(folder) != canonical(ceiling), canonical(parent) != canonical(folder) else { return nil }
        return parent
    }

    private static func canonical(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func children(of folder: URL) throws -> [URL] {
        try contents(of: folder).filter(isPlainFolder).map {
            folder.appending(component: $0.lastPathComponent, directoryHint: .isDirectory)
        }.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    private static func last(in folder: URL, subfolders: Bool, holds: (URL) -> Bool) throws -> URL? {
        try Task.checkCancellation()
        if subfolders, let children = try? children(of: folder) {
            for child in children.reversed() {
                if let last = try last(in: child, subfolders: true, holds: holds) { return last }
            }
        }
        return try counts(folder, subfolders: false, holds: holds) ? folder : nil
    }

    private static func counts(_ folder: URL, subfolders: Bool, holds: (URL) -> Bool) throws -> Bool {
        try Task.checkCancellation()
        guard let urls = try? contents(of: folder) else { return false }
        if urls.contains(where: holds) { return true }
        guard subfolders else { return false }
        for url in urls where isPlainFolder(url) {
            if try counts(url, subfolders: true, holds: holds) { return true }
        }
        return false
    }
}
