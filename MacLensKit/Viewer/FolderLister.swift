import Darwin
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

public struct FolderLister: FolderListing {
    public init() {}

    public func pictures(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL] {
        try await Self.list(folder, subfolders: subfolders, order: order, videos: false)
    }

    public func items(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL] {
        try await Self.list(folder, subfolders: subfolders, order: order, videos: true)
    }

    public func ordered(_ urls: [URL], by order: FolderOrder) async throws -> [URL] {
        try await Self.sorted(urls, by: order)
    }

    public func isVideo(_ url: URL) -> Bool {
        VideoFormats.isVideo(url)
    }

    public func isFolder(_ url: URL) async -> Bool {
        await Self.checkFolder(url)
    }

    public func exists(_ url: URL) async -> Bool {
        await Self.checkExists(url)
    }

    public func children(of folder: URL) async throws -> [URL] {
        try await Self.entries(of: folder)
    }

    public func nextFolder(after folder: URL, subfolders: Bool) async throws -> URL? {
        try await Self.next(after: folder, subfolders: subfolders, ceiling: nil, holds: Self.isItem)
    }

    public func previousFolder(before folder: URL, subfolders: Bool) async throws -> URL? {
        try await Self.previous(before: folder, subfolders: subfolders, ceiling: nil, holds: Self.isItem)
    }

    @concurrent
    private static func list(_ folder: URL, subfolders: Bool, order: FolderOrder, videos: Bool) async throws -> [URL] {
        var found: [Listed] = []
        var known: [UTType: Bool] = [:]
        try collect(in: folder, path: [], subfolders: subfolders, videos: videos, keys: prefetched(for: order.key), into: &found, known: &known)
        return try await ordered(found, by: order)
    }

    @concurrent
    private static func sorted(_ urls: [URL], by order: FolderOrder) async throws -> [URL] {
        let fresh = urls.map { URL(filePath: $0.path(percentEncoded: false), directoryHint: .notDirectory) }
        let given = Dictionary(zip(fresh, urls)) { first, _ in first }
        let items = fresh.map { Listed(url: $0, path: [$0.lastPathComponent, $0.deletingLastPathComponent().path(percentEncoded: false)]) }
        return try await ordered(items, by: order).map { given[$0] ?? $0 }
    }

    static func collect(
        in folder: URL, path: [String], subfolders: Bool, videos: Bool, keys: [URLResourceKey], into found: inout [Listed], known: inout [UTType: Bool]
    ) throws {
        try Task.checkCancellation()
        let urls: [URL]
        do {
            urls = try contents(of: folder, keys: keys)
        } catch where !path.isEmpty {
            return
        }
        var stills: Set<String> = []
        var clips: [Listed] = []
        for url in urls {
            let name = url.lastPathComponent
            if subfolders, isPlainFolder(url) {
                try collect(in: folder.appending(component: name, directoryHint: .isDirectory), path: path + [name], subfolders: true, videos: videos, keys: keys, into: &found, known: &known)
            } else if ImageFormats.isImage(url, known: &known) {
                found.append(Listed(url: folder.appending(component: name, directoryHint: .notDirectory), path: path + [name], source: url))
                if videos, MotionPhotoFinder.stills.contains(url.pathExtension.lowercased()) { stills.insert(stem(of: url)) }
            } else if videos, VideoFormats.isListedVideo(url) {
                clips.append(Listed(url: folder.appending(component: name, directoryHint: .notDirectory), path: path + [name], source: url))
            }
        }
        found += clips.filter { !(["mov", "mp4"].contains($0.url.pathExtension.lowercased()) && stills.contains(stem(of: $0.url))) }
    }

    @concurrent
    private static func entries(of folder: URL) async throws -> [URL] {
        let names = { (urls: [URL]) in
            urls.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        let urls = try contents(of: folder)
        let folders = urls.filter { isPlainFolder($0) }
        let items = urls.filter { !isPlainFolder($0) && isItem($0) }
        return names(folders).map { folder.appending(component: $0, directoryHint: .isDirectory) }
            + names(items).map { folder.appending(component: $0, directoryHint: .notDirectory) }
    }

    private static func stem(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent.lowercased()
    }

    private static func resolved(_ url: URL) -> URL {
        guard let real = realpath(url.path(percentEncoded: false), nil) else { return url }
        defer { free(real) }
        return URL(filePath: String(cString: real), directoryHint: .isDirectory)
    }

    static func contents(of folder: URL, keys: [URLResourceKey] = []) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: resolved(folder), includingPropertiesForKeys: [.contentTypeKey, .isRegularFileKey, .isDirectoryKey, .isPackageKey] + keys,
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotListFolder)
        }
    }

    static func isPlainFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }

    @concurrent
    private static func checkFolder(_ url: URL) async -> Bool {
        isPlainFolder(resolved(url))
    }

    @concurrent
    private static func checkExists(_ url: URL) async -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }
}
