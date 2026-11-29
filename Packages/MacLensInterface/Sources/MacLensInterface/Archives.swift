import Foundation
import SwiftUI

public struct ArchivePage: Sendable, Equatable {
    public let entry: String
    public let position: Int
    public let file: URL
    public let modified: Date?
    public let size: Int64?

    public init(entry: String, position: Int, file: URL, modified: Date? = nil, size: Int64? = nil) {
        self.entry = entry
        self.position = position
        self.file = file
        self.modified = modified
        self.size = size
    }
}

public enum ArchiveEvent: Sendable, Equatable {
    case read(String)
    case unreadable(String)
    case finished
    case stopped
    case diskFull
}

public struct OpenedArchive: Sendable {
    public let archive: URL
    public let folder: URL
    public let pages: [ArchivePage]
    public let start: Int
    public let events: AsyncStream<ArchiveEvent>

    public init(archive: URL, folder: URL, pages: [ArchivePage], start: Int, events: AsyncStream<ArchiveEvent>) {
        self.archive = archive
        self.folder = folder
        self.pages = pages
        self.start = start
        self.events = events
    }
}

public protocol ArchiveReading: Sendable {
    func isArchive(_ url: URL) -> Bool
    func open(_ archive: URL, at entry: String?, password: String?, order: FolderOrder, byFolder: Bool) async throws -> OpenedArchive
    func ordered(_ pages: [ArchivePage], order: FolderOrder, byFolder: Bool) -> [ArchivePage]
    func close(_ archive: OpenedArchive) async
    func sweep() async
    func closeAll() async
    func neighbour(of archive: URL, forward: Bool, subfolders: Bool, order: FolderOrder) async throws -> URL?
}

public extension EnvironmentValues {
    @Entry var archiveReader: any ArchiveReading = MissingArchiveReader()
}
