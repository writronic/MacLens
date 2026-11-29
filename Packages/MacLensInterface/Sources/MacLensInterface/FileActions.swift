import Foundation
import SwiftUI

public enum DownloadEvent: Sendable, Equatable {
    case progress(Double?)
    case finished(URL)
}

public protocol FileOperating: Sendable {
    func trash(_ file: URL) async throws -> URL
    func deleteImmediately(_ file: URL) async throws
    func rename(_ file: URL, to name: String) async throws -> URL
    func move(_ file: URL, to destination: URL) async throws
    func duplicate(_ file: URL) async throws -> URL
    func contents(of file: URL) async throws -> Data
    func keepUntitled(_ data: Data, named name: String) async throws -> URL
    func add(_ data: Data, named name: String, to folder: URL) async throws -> URL
}

public protocol Downloading: Sendable {
    func download(_ address: URL) -> AsyncThrowingStream<DownloadEvent, any Error>
}

public extension EnvironmentValues {
    @Entry var fileOperations: any FileOperating = MissingFileOperations()
    @Entry var downloader: any Downloading = MissingDownloader()
}
