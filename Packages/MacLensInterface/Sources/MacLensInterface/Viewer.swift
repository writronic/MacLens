import Foundation
import SwiftUI

public protocol FolderListing: Sendable {
    func pictures(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL]
    func items(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL]
    func ordered(_ urls: [URL], by order: FolderOrder) async throws -> [URL]
    func isVideo(_ url: URL) -> Bool
    func isFolder(_ url: URL) async -> Bool
    func exists(_ url: URL) async -> Bool
    func children(of folder: URL) async throws -> [URL]
    func nextFolder(after folder: URL, subfolders: Bool) async throws -> URL?
    func previousFolder(before folder: URL, subfolders: Bool) async throws -> URL?
}

public extension EnvironmentValues {
    @Entry var folderLister: any FolderListing = MissingFolderLister()
}
