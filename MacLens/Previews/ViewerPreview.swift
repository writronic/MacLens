import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import SwiftUI

nonisolated struct PreviewImageCache: ImageCaching {
    func preview(_ url: URL) async throws -> ImagePreview {
        ImagePreview(pixelSize: CGSize(width: 1500, height: 1000), pageCount: 1, thumbnail: nil)
    }

    func load(_ request: ImageRequest) async throws -> DecodedImage {
        let url = request.url
        if url.lastPathComponent == "Slow.jpg" { try await Task.sleep(for: .seconds(3600)) }
        guard url.pathExtension == "jpg",
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: 1500, height: 1000, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw MacLensError.cannotOpen }
        context.setFillColor(red: 0.43, green: 0.66, blue: 0.86, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1500, height: 1000))
        guard let image = context.makeImage() else { throw MacLensError.cannotOpen }
        return DecodedImage(image: image, pixelSize: CGSize(width: 1500, height: 1000))
    }

    func keptImage(for request: ImageRequest) -> DecodedImage? { nil }

    func keep(_ requests: [ImageRequest], for viewer: ViewerID) async {}

    func forget(_ urls: Set<URL>) async {}

    func release(_ viewer: ViewerID) async {}
}

nonisolated struct PreviewFolderLister: FolderListing {
    func pictures(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL] {
        folder.lastPathComponent == "Empty" ? [] : (1...42).map { folder.appending(component: "Photo \($0).jpg") }
    }

    func items(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL] {
        try await pictures(in: folder, subfolders: subfolders, order: order)
    }

    func ordered(_ urls: [URL], by order: FolderOrder) async throws -> [URL] {
        urls
    }

    func isVideo(_ url: URL) -> Bool {
        ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased())
    }

    func isFolder(_ url: URL) async -> Bool {
        url.hasDirectoryPath
    }

    func exists(_ url: URL) async -> Bool {
        true
    }

    func children(of folder: URL) async throws -> [URL] {
        ["Holiday", "Work"].map { folder.appending(component: $0, directoryHint: .isDirectory) }
            + (1...3).map { folder.appending(component: "Photo \($0).jpg", directoryHint: .notDirectory) }
    }

    func nextFolder(after folder: URL, subfolders: Bool) async throws -> URL? {
        nil
    }

    func previousFolder(before folder: URL, subfolders: Bool) async throws -> URL? {
        nil
    }
}

nonisolated struct PreviewFolderWatcher: FolderWatching {
    func changes(in folder: URL, subfolders: Bool) throws -> AsyncStream<FolderChange> {
        AsyncStream { _ in }
    }

    func changes(among files: [URL]) throws -> AsyncStream<FolderChange> {
        AsyncStream { _ in }
    }
}

nonisolated struct PreviewFileOperations: FileOperating {
    func trash(_ file: URL) async throws -> URL {
        URL(filePath: "/.Trash/" + file.lastPathComponent)
    }

    func deleteImmediately(_ file: URL) async throws {}

    func rename(_ file: URL, to name: String) async throws -> URL {
        file.deletingLastPathComponent().appending(component: name)
    }

    func move(_ file: URL, to destination: URL) async throws {}

    func duplicate(_ file: URL) async throws -> URL {
        let name = file.deletingPathExtension().lastPathComponent + " copy"
        return file.deletingLastPathComponent().appending(component: name).appendingPathExtension(file.pathExtension)
    }

    func contents(of file: URL) async throws -> Data {
        Data(file.lastPathComponent.utf8)
    }

    func keepUntitled(_ data: Data, named name: String) async throws -> URL {
        URL(filePath: "/Pictures/" + name)
    }

    func add(_ data: Data, named name: String, to folder: URL) async throws -> URL {
        folder.appending(component: name)
    }
}

nonisolated struct PreviewDownloader: Downloading {
    func download(_ address: URL) -> AsyncThrowingStream<DownloadEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.progress(1))
            continuation.yield(.finished(URL(filePath: "/Pictures/Photo 3.jpg")))
            continuation.finish()
        }
    }
}

@MainActor
private func previewRecents() -> RecentsModel {
    guard let defaults = UserDefaults(suiteName: "com.writronic.maclens.preview.\(UUID().uuidString)") else { fatalError("no preview defaults") }
    return RecentsModel(defaults: defaults, note: { _ in }, clearSystem: {})
}

@MainActor
private func viewer(opening name: String?) -> some View {
    let delegate = AppDelegate()
    if let name {
        delegate.application(NSApplication.shared, open: [URL(filePath: "/Pictures/" + name)])
    }
    return ViewerRoot(delegate: delegate, types: [])
        .environment(\.imageCache, PreviewImageCache())
        .environment(\.folderLister, PreviewFolderLister())
        .environment(\.folderWatcher, PreviewFolderWatcher())
        .environment(\.fileOperations, PreviewFileOperations())
        .environment(\.downloader, PreviewDownloader())
        .environment(\.thumbnailLoader, PreviewThumbnailLoader())
        .environment(\.metadataEditor, PreviewMetadataEditor())
        .environment(\.animationReader, PreviewAnimationReader())
        .environment(\.motionPhotoFinder, PreviewMotionPhotoFinder())
        .environment(\.archiveReader, PreviewArchiveReader())
        .environment(\.pictureEditor, PreviewPictureEditor())
        .environment(\.videoEngine, PreviewVideoEngine())
        .environmentObject(previewRecents())
        .frame(width: 1260, height: 800)
}

#Preview("Empty") { viewer(opening: nil) }

#Preview("Viewer") { viewer(opening: "Photo 3.jpg") }

#Preview("Cannot open") { viewer(opening: "Broken.heic") }

#Preview("Loading") { viewer(opening: "Slow.jpg") }

#Preview("Empty folder") { viewer(opening: "Empty/") }
