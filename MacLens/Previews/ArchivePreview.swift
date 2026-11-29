import Foundation
import MacLensInterface

nonisolated struct PreviewArchiveReader: ArchiveReading {
    func isArchive(_ url: URL) -> Bool { false }
    func open(_ archive: URL, at entry: String?, password: String?, order: FolderOrder, byFolder: Bool) async throws -> OpenedArchive {
        throw MacLensError.damagedArchive
    }
    func ordered(_ pages: [ArchivePage], order: FolderOrder, byFolder: Bool) -> [ArchivePage] { pages }
    func close(_ archive: OpenedArchive) async {}
    func sweep() async {}
    func closeAll() async {}
    func neighbour(of archive: URL, forward: Bool, subfolders: Bool, order: FolderOrder) async throws -> URL? { nil }
}
