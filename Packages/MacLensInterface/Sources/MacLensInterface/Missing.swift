import CoreGraphics
import Foundation

enum Missing {
    static func trap(_ key: String) -> Never {
        fatalError("Inject \\.\(key) into the environment before using it.")
    }
}

struct MissingImageCache: ImageCaching {
    func preview(_ url: URL) async throws -> ImagePreview { Missing.trap("imageCache") }
    func load(_ request: ImageRequest) async throws -> DecodedImage { Missing.trap("imageCache") }
    func keptImage(for request: ImageRequest) -> DecodedImage? { Missing.trap("imageCache") }
    func keep(_ requests: [ImageRequest], for viewer: ViewerID) async { Missing.trap("imageCache") }
    func forget(_ urls: Set<URL>) async { Missing.trap("imageCache") }
    func release(_ viewer: ViewerID) async { Missing.trap("imageCache") }
}

struct MissingFolderLister: FolderListing {
    func pictures(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL] { Missing.trap("folderLister") }
    func items(in folder: URL, subfolders: Bool, order: FolderOrder) async throws -> [URL] { Missing.trap("folderLister") }
    func ordered(_ urls: [URL], by order: FolderOrder) async throws -> [URL] { Missing.trap("folderLister") }
    func isVideo(_ url: URL) -> Bool { Missing.trap("folderLister") }
    func isFolder(_ url: URL) async -> Bool { Missing.trap("folderLister") }
    func exists(_ url: URL) async -> Bool { Missing.trap("folderLister") }
    func children(of folder: URL) async throws -> [URL] { Missing.trap("folderLister") }
    func nextFolder(after folder: URL, subfolders: Bool) async throws -> URL? { Missing.trap("folderLister") }
    func previousFolder(before folder: URL, subfolders: Bool) async throws -> URL? { Missing.trap("folderLister") }
}

struct MissingFolderWatcher: FolderWatching {
    func changes(in folder: URL, subfolders: Bool) throws -> AsyncStream<FolderChange> { Missing.trap("folderWatcher") }
    func changes(among files: [URL]) throws -> AsyncStream<FolderChange> { Missing.trap("folderWatcher") }
}

struct MissingFileOperations: FileOperating {
    func trash(_ file: URL) async throws -> URL { Missing.trap("fileOperations") }
    func deleteImmediately(_ file: URL) async throws { Missing.trap("fileOperations") }
    func rename(_ file: URL, to name: String) async throws -> URL { Missing.trap("fileOperations") }
    func move(_ file: URL, to destination: URL) async throws { Missing.trap("fileOperations") }
    func duplicate(_ file: URL) async throws -> URL { Missing.trap("fileOperations") }
    func contents(of file: URL) async throws -> Data { Missing.trap("fileOperations") }
    func keepUntitled(_ data: Data, named name: String) async throws -> URL { Missing.trap("fileOperations") }
    func add(_ data: Data, named name: String, to folder: URL) async throws -> URL { Missing.trap("fileOperations") }
}

struct MissingDownloader: Downloading {
    func download(_ address: URL) -> AsyncThrowingStream<DownloadEvent, any Error> { Missing.trap("downloader") }
}

struct MissingThumbnailLoader: ThumbnailLoading {
    func facts(of url: URL) async throws -> FileFacts { Missing.trap("thumbnailLoader") }
    func thumbnail(of url: URL, fitting box: CGSize, filling: Bool) async throws -> CGImage { Missing.trap("thumbnailLoader") }
}

struct MissingMetadataEditor: MetadataEditing {
    func info(for url: URL) async throws -> PictureInfo { Missing.trap("metadataEditor") }
    func apply(_ change: MetadataChange, to url: URL) async throws { Missing.trap("metadataEditor") }
}

struct MissingAnimationReader: AnimationReading {
    func animation(at url: URL) async throws -> (any AnimatedPicture)? { Missing.trap("animationReader") }
}

struct MissingMotionPhotoFinder: MotionPhotoFinding {
    func clip(for picture: URL) async throws -> MotionClip? { Missing.trap("motionPhotoFinder") }
    func discard(_ clip: MotionClip) async { Missing.trap("motionPhotoFinder") }
}

struct MissingArchiveReader: ArchiveReading {
    func isArchive(_ url: URL) -> Bool { Missing.trap("archiveReader") }
    func open(_ archive: URL, at entry: String?, password: String?, order: FolderOrder, byFolder: Bool) async throws -> OpenedArchive { Missing.trap("archiveReader") }
    func ordered(_ pages: [ArchivePage], order: FolderOrder, byFolder: Bool) -> [ArchivePage] { Missing.trap("archiveReader") }
    func close(_ archive: OpenedArchive) async { Missing.trap("archiveReader") }
    func sweep() async { Missing.trap("archiveReader") }
    func closeAll() async { Missing.trap("archiveReader") }
    func neighbour(of archive: URL, forward: Bool, subfolders: Bool, order: FolderOrder) async throws -> URL? { Missing.trap("archiveReader") }
}

struct MissingVideoEngine: VideoEngineStoring {
    func states() -> AsyncStream<VideoEngineState> { Missing.trap("videoEngine") }
    func download() async { Missing.trap("videoEngine") }
    func cancel() async { Missing.trap("videoEngine") }
    func remove() async { Missing.trap("videoEngine") }
    func checkForUpdate(installing: Bool) async { Missing.trap("videoEngine") }
    func makePlayer() async throws -> any VideoEnginePlaying { Missing.trap("videoEngine") }
    func poster(of url: URL, side: Int) async throws -> CGImage { Missing.trap("videoEngine") }
}

struct MissingPictureEditor: PictureEditing {
    func writableFormats() -> [PictureFormat] { Missing.trap("pictureEditor") }
    func render(_ picture: CGImage, sourceSize: CGSize, edit: PictureEdit) async throws -> CGImage { Missing.trap("pictureEditor") }
    func save(_ source: PictureSource, edit: PictureEdit, as format: PictureFormat, quality: Double, to destination: URL) async throws -> SavedPicture { Missing.trap("pictureEditor") }
    func optimize(_ url: URL) async throws -> SavedPicture? { Missing.trap("pictureEditor") }
    func swapBack(_ saved: SavedPicture) async throws { Missing.trap("pictureEditor") }
    func discardBackups() { Missing.trap("pictureEditor") }
}
