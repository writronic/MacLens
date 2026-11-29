import CoreGraphics
import CoreImage
import Darwin
import Foundation
import MacLensInterface
import Metal
import os

public struct PictureEditor: PictureEditing {
    struct State: Sendable {
        var context: CIContext?
        var contextsMade = 0
        var backups: [URL] = []
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    let cubes = OSAllocatedUnfairLock(initialState: CubeCache())
    let swaps: @Sendable (URL) -> Bool
    let waits: Duration

    public init() {
        self.init { (try? $0.resourceValues(forKeys: [.volumeSupportsSwapRenamingKey]).volumeSupportsSwapRenaming) == true }
    }

    init(waits: Duration = .seconds(30), swaps: @escaping @Sendable (URL) -> Bool) {
        self.waits = waits
        self.swaps = swaps
    }

    var contextsMade: Int { state.withLock { $0.contextsMade } }

    func context() -> CIContext {
        state.withLock { state in
            if let context = state.context { return context }
            let context = MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0) } ?? CIContext(options: nil)
            state.context = context
            state.contextsMade += 1
            return context
        }
    }

    func keep(_ folder: URL) {
        state.withLock { $0.backups.append(folder) }
    }

    public func writableFormats() -> [PictureFormat] {
        PictureWriter.writable()
    }

    public func render(_ picture: CGImage, sourceSize: CGSize, edit: PictureEdit) async throws -> CGImage {
        try await Self.render(picture, sourceSize: sourceSize, edit: edit, editor: self)
    }

    public func save(_ source: PictureSource, edit: PictureEdit, as format: PictureFormat, quality: Double, to destination: URL) async throws -> SavedPicture {
        try await Self.save(source, edit: edit, as: format, quality: quality, to: destination, editor: self)
    }

    public func optimize(_ url: URL) async throws -> SavedPicture? {
        try await Self.optimize(url, editor: self)
    }

    public func swapBack(_ saved: SavedPicture) async throws {
        do {
            try await Self.swapBack(saved, editor: self)
        } catch {
            if let backup = saved.backup, FileManager.default.fileExists(atPath: backup.path(percentEncoded: false)) {
                let folder = backup.deletingLastPathComponent().standardizedFileURL.path
                state.withLock { $0.backups.removeAll { $0.standardizedFileURL.path == folder } }
            }
            throw error
        }
    }

    public func discardBackups() {
        let folders = state.withLock { state in
            defer { state.backups = [] }
            return state.backups
        }
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }

    @concurrent
    private static func render(_ picture: CGImage, sourceSize: CGSize, edit: PictureEdit, editor: PictureEditor) async throws -> CGImage {
        guard sourceSize.width > 0, sourceSize.height > 0 else { throw MacLensError.cannotEdit }
        let scale = CGSize(width: CGFloat(picture.width) / sourceSize.width, height: CGFloat(picture.height) / sourceSize.height)
        do {
            return try EditPipeline.edited(picture, edit: edit, scale: scale, cubes: editor.cubes, context: editor.context)
        } catch {
            throw MacLensError.cannotEdit
        }
    }

    @concurrent
    private static func save(
        _ source: PictureSource, edit: PictureEdit, as format: PictureFormat, quality: Double, to destination: URL, editor: PictureEditor
    ) async throws -> SavedPicture {
        do {
            var source = source
            var quality = quality
            var kept: KeptMetadata?
            if case .file(let url) = source, ImageLoader.ownFormat(url) == .jxl, format == .jpegXL {
                let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                if edit.onlyPage == nil, JXLWriter.isAnimated(bytes) { throw MacLensError.cannotSave }
                if !edit.reencodes, JXLWriter.isLossless(bytes) { quality = 1 }
            }
            if case .file(let url) = source, ImageLoader.ownFormat(url) != nil || url.pathExtension.lowercased() == "livp" {
                let decoded = try await ImageLoader().load(ImageRequest(url: url, page: edit.onlyPage ?? 0))
                guard decoded.isComplete else { throw MacLensError.cannotSave }
                kept = await KeptMetadata.read(url)
                source = .image(decoded.image)
            }
            return try await PictureWriter.save(source, edit: edit, as: format, quality: quality, to: destination, editor: editor, keeping: kept)
        } catch let error as CancellationError {
            throw error
        } catch MacLensError.cannotEdit {
            throw MacLensError.cannotEdit
        } catch {
            throw MacLensError(saving: error)
        }
    }

    @concurrent
    private static func optimize(_ url: URL, editor: PictureEditor) async throws -> SavedPicture? {
        do {
            return try await PictureWriter.stage(url, editor: editor) { staged in
                guard let smaller = try PictureOptimizer.smaller(url) else { throw PictureOptimizer.Unchanged() }
                try smaller.write(to: staged)
            }
        } catch is PictureOptimizer.Unchanged {
            return nil
        } catch MacLensError.unsupportedFormat {
            throw MacLensError.unsupportedFormat
        } catch let error as CancellationError {
            throw error
        } catch {
            throw MacLensError(saving: error)
        }
    }

    @concurrent
    private static func swapBack(_ saved: SavedPicture, editor: PictureEditor) async throws {
        guard let backup = saved.backup else { throw MacLensError.cannotSave }
        do {
            try await MetadataWriter.coordinate(saved.url.resolvingSymlinksInPath(), until: ContinuousClock.now + editor.waits) { try swap($0, with: backup, editor: editor) }
        } catch {
            throw MacLensError(saving: error)
        }
    }

    static func swap(
        _ url: URL, with backup: URL, editor: PictureEditor,
        replacing: (URL, URL) throws -> Void = { _ = try FileManager.default.replaceItemAt($0, withItemAt: $1, backupItemName: nil, options: []) }
    ) throws {
        if editor.swaps(url), renamex_np(backup.path(percentEncoded: false), url.path(percentEncoded: false), UInt32(RENAME_SWAP)) == 0 { return }
        let manager = FileManager.default
        let hold = try PictureWriter.replacementFolder(near: url)
        let held = hold.appending(component: url.lastPathComponent)
        do {
            try manager.copyItem(at: url, to: held)
        } catch {
            try? manager.removeItem(at: hold)
            throw error
        }
        do {
            try PictureWriter.keepingQuarantine(of: url) { try replacing(url, backup) }
        } catch {
            if manager.contentsEqual(atPath: url.path(percentEncoded: false), andPath: held.path(percentEncoded: false)) {
                try? manager.removeItem(at: hold)
            } else {
                PictureWriter.log.error("A swap back failed and moved the file away: \(String(describing: error))")
                do {
                    try BatchResizer.keep(held, in: url.deletingLastPathComponent())
                    try? manager.removeItem(at: hold)
                } catch {
                    PictureWriter.log.error("Could not put the file back beside its place: \(String(describing: error))")
                }
            }
            throw error
        }
        try manager.moveItem(at: held, to: backup)
        try? manager.removeItem(at: hold)
    }
}
