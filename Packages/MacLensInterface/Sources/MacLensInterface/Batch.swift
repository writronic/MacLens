import Foundation

public enum BatchResize: Sendable, Equatable, Codable {
    case original
    case percent(Double)
    case width(Int)
    case height(Int)
    case size(width: Int, height: Int, keepsAspect: Bool)
}

public enum BatchCompression: String, Sendable, Equatable, Codable, CaseIterable {
    case none
    case lossless
    case lossy
}

public struct BatchThumbnailSet: Sendable, Equatable, Codable {
    public var folder: String
    public var resize: BatchResize

    public init(folder: String, resize: BatchResize) {
        self.folder = folder
        self.resize = resize
    }
}

public struct BatchJob: Sendable, Equatable {
    public var files: [URL]
    public var outputFolder: URL
    public var backupFolderName: String
    public var resize: BatchResize
    public var format: PictureFormat?
    public var quality: Double?
    public var compression: BatchCompression
    public var thumbnails: [BatchThumbnailSet]

    public init(
        files: [URL], outputFolder: URL, backupFolderName: String, resize: BatchResize, format: PictureFormat?,
        quality: Double?, compression: BatchCompression, thumbnails: [BatchThumbnailSet]
    ) {
        self.files = files
        self.outputFolder = outputFolder
        self.backupFolderName = backupFolderName
        self.resize = resize
        self.format = format
        self.quality = quality
        self.compression = compression
        self.thumbnails = thumbnails
    }
}

public struct BatchLine: Sendable, Equatable {
    public let source: URL
    public let output: URL?
    public let thumbnailSet: String?
    public let oldBytes: Int64?
    public let newBytes: Int64?
    public let failure: MacLensError?

    public init(source: URL, output: URL?, thumbnailSet: String?, oldBytes: Int64?, newBytes: Int64?, failure: MacLensError?) {
        self.source = source
        self.output = output
        self.thumbnailSet = thumbnailSet
        self.oldBytes = oldBytes
        self.newBytes = newBytes
        self.failure = failure
    }
}

public enum BatchEvent: Sendable, Equatable {
    case wrote(BatchLine)
    case backedUp(folder: URL)
    case finished(cancelled: Bool)
}

public struct BatchRun: Sendable {
    public let events: AsyncStream<BatchEvent>
    public let cancel: @Sendable () -> Void

    public init(events: AsyncStream<BatchEvent>, cancel: @escaping @Sendable () -> Void) {
        self.events = events
        self.cancel = cancel
    }
}

public protocol BatchResizing: Sendable {
    func run(_ job: BatchJob) -> BatchRun
}
