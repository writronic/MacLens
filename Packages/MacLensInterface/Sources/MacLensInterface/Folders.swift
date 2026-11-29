import Foundation
import SwiftUI

public enum SortKey: String, Sendable, CaseIterable {
    case name, kind, size, dateCreated, dateModified, dateLastOpened, dateCaptured, random
}

public struct FolderOrder: Sendable, Equatable {
    public var key: SortKey
    public var ascending: Bool
    public var seed: UInt64

    public init(key: SortKey = .name, ascending: Bool = true, seed: UInt64 = 0) {
        self.key = key
        self.ascending = ascending
        self.seed = seed
    }
}

public enum FolderChange: Sendable, Equatable {
    case files(renamed: [URL: URL], modified: Set<URL>)
    case attributes(Set<URL>)
    case moved(to: URL)
    case gone
}

public protocol FolderWatching: Sendable {
    func changes(in folder: URL, subfolders: Bool) throws -> AsyncStream<FolderChange>
    func changes(among files: [URL]) throws -> AsyncStream<FolderChange>
}

public extension EnvironmentValues {
    @Entry var folderWatcher: any FolderWatching = MissingFolderWatcher()
}
