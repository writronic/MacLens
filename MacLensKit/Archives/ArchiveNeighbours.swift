import Foundation
import MacLensInterface

extension ArchiveReader {
    @concurrent
    static func neighbour(of archive: URL, forward: Bool, subfolders: Bool, order: FolderOrder, ceiling: URL?) async throws -> URL? {
        try Task.checkCancellation()
        var folder = archive.deletingLastPathComponent()
        let here = try await archives(in: folder, order: order)
        if let position = here.firstIndex(where: { $0.lastPathComponent == archive.lastPathComponent }) {
            let next = position + (forward ? 1 : -1)
            if here.indices.contains(next) { return here[next] }
        } else if let edge = forward ? here.first : here.last {
            return edge
        }
        while let found = try await forward
            ? FolderLister.next(after: folder, subfolders: subfolders, ceiling: ceiling, holds: isArchiveFile)
            : FolderLister.previous(before: folder, subfolders: subfolders, ceiling: ceiling, holds: isArchiveFile) {
            let held = try await archives(in: found, order: order)
            if let edge = forward ? held.first : held.last { return edge }
            folder = found
        }
        return nil
    }

    private static func archives(in folder: URL, order: FolderOrder) async throws -> [URL] {
        let listed = try FolderLister.contents(of: folder).filter(isArchiveFile).map {
            let name = $0.lastPathComponent
            return FolderLister.Listed(url: folder.appending(component: name, directoryHint: .notDirectory), path: [name])
        }
        return try await FolderLister.ordered(listed, by: order)
    }

    private static func isArchiveFile(_ url: URL) -> Bool {
        guard ArchiveFormats.extensions.contains(url.pathExtension.lowercased()) else { return false }
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }
}
