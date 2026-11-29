import CoreGraphics
import Darwin
import Foundation
import ImageIO
import MacLensInterface
import os
import UniformTypeIdentifiers

public struct BatchResizer: BatchResizing {
    static let saveQuality = 0.85
    static let lossyQuality = 0.8
    static let lossyFormats: Set<PictureFormat> = [.jpeg, .heic, .avif, .webp, .jpegXL]
    static let log = Logger(subsystem: "com.writronic.maclens", category: "batch")

    struct Output: Sendable {
        let url: URL?
        let size: CGSize?
        let set: String?
    }

    struct Item: Sendable {
        let source: URL
        let oldBytes: Int64?
        let format: PictureFormat
        let quality: Double
        let reencodes: Bool
        let cost: Int64
        let outputs: [Output]
    }

    enum Entry: Sendable {
        case failed(BatchLine)
        case ready(Item)
    }

    struct Done: Sendable {
        let cost: Int64
        let lines: [BatchLine]
        let backedUp: Bool
    }

    let budget: Int64

    public init() {
        self.init(budget: 2 << 30)
    }

    init(budget: Int64) {
        self.budget = budget
    }

    public func run(_ job: BatchJob) -> BatchRun {
        let (events, sink) = AsyncStream.makeStream(of: BatchEvent.self)
        let task = Task { [budget] in
            await Self.produce(job, budget: budget) { sink.yield($0) }
            sink.finish()
        }
        sink.onTermination = { _ in task.cancel() }
        return BatchRun(events: events, cancel: { task.cancel() })
    }

    @concurrent
    static func produce(_ job: BatchJob, budget: Int64, emit: @escaping @Sendable (BatchEvent) -> Void) async {
        guard !Task.isCancelled else { return emit(.finished(cancelled: true)) }
        let editor = PictureEditor()
        let entries = plan(job, writable: editor.writableFormats())
        let width = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)
        let cancelled = await withTaskGroup(of: Done.self, returning: Bool.self) { group in
            var running = 0
            var inFlight: Int64 = 0
            var announced = false
            func take(_ done: Done) {
                running -= 1
                inFlight -= done.cost
                if done.backedUp, !announced {
                    announced = true
                    emit(.backedUp(folder: backups(job)))
                }
                for line in done.lines { emit(.wrote(line)) }
            }
            var cancelled = false
            files: for entry in entries {
                guard !Task.isCancelled else {
                    cancelled = true
                    break files
                }
                guard case .ready(let item) = entry else {
                    if case .failed(let line) = entry { emit(.wrote(line)) }
                    continue
                }
                while running > 0, running >= width || inFlight + item.cost > budget {
                    guard let done = await group.next() else { break }
                    take(done)
                }
                guard !Task.isCancelled else {
                    cancelled = true
                    break files
                }
                running += 1
                inFlight += item.cost
                group.addTask { await started(item, job, editor) }
            }
            for await done in group { take(done) }
            return cancelled
        }
        editor.discardBackups()
        emit(.finished(cancelled: cancelled))
    }

    static func started(_ item: Item, _ job: BatchJob, _ editor: PictureEditor) async -> Done {
        await Task { await write(item, job, editor) }.value
    }
}

extension BatchResizer {
    static func plan(_ job: BatchJob, writable: [PictureFormat]) -> [Entry] {
        let inputs = Set(job.files.map(key))
        let refused = !valid(job.backupFolderName)
        var used: Set<String> = []
        let entries = job.files.map { source -> Entry in
            let oldBytes = bytes(source)
            let header: (format: PictureFormat, type: String, size: CGSize)
            do {
                header = try read(source, job.format, writable)
            } catch {
                let failure = error as? MacLensError ?? .cannotOpen
                return .failed(BatchLine(source: source, output: nil, thumbnailSet: nil, oldBytes: oldBytes, newBytes: nil, failure: failure))
            }
            let reencodes = (job.quality != nil || job.compression == .lossy) && lossyFormats.contains(header.format)
            let base = source.deletingPathExtension().lastPathComponent
            let ext = header.format.rawValue == header.type ? source.pathExtension : UTType(header.format.rawValue)?.preferredFilenameExtension ?? source.pathExtension
            let destinations: [(folder: URL?, resize: BatchResize, set: String?)] = job.thumbnails.map { set in
                (valid(set.folder) ? job.outputFolder.appending(component: set.folder, directoryHint: .isDirectory) : nil, set.resize, set.folder)
            } + [(job.outputFolder, job.resize, nil)]
            let outputs = destinations.map { folder, resize, set in
                let resized = target(resize, header.size)
                if let resized, !fits(resized) { return Output(url: nil, size: nil, set: set) }
                guard let folder, !refused else { return Output(url: nil, size: resized, set: set) }
                var number = 1
                while true {
                    let url = folder.appending(component: name(base, ext, number))
                    let taken = key(url)
                    if !used.contains(taken), taken == key(source) || !inputs.contains(taken) {
                        used.insert(taken)
                        return Output(url: url, size: resized, set: set)
                    }
                    number += 1
                }
            }
            let largest = outputs.map { pixels($0.size ?? header.size) }.max() ?? 0
            let quality = job.quality ?? (job.compression == .lossy && lossyFormats.contains(header.format) ? lossyQuality : saveQuality)
            return .ready(Item(source: source, oldBytes: oldBytes, format: header.format, quality: quality, reencodes: reencodes, cost: pixels(header.size) + largest, outputs: outputs))
        }
        let folders = Set(entries.flatMap { entry -> [URL] in
            guard case .ready(let item) = entry else { return [] }
            return item.outputs.compactMap { $0.url?.deletingLastPathComponent() }
        })
        for folder in folders { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return entries
    }

    static func read(_ url: URL, _ format: PictureFormat?, _ writable: [PictureFormat]) throws -> (format: PictureFormat, type: String, size: CGSize) {
        try ImageLoader.check(url)
        guard url.pathExtension.lowercased() != "livp" else { throw MacLensError.cannotSave }
        if ImageLoader.ownFormat(url) != nil {
            let size = try ImageLoader.readNativePreview(url).pixelSize
            guard size.width > 0, size.height > 0 else { throw MacLensError.damaged }
            guard let target = format, writable.contains(target) else { throw MacLensError.cannotSave }
            return (target, "", size)
        }
        let (source, type) = try ImageLoader.open(url)
        let size = ImageLoader.uprightSize(ImageLoader.imageProperties(source, CGImageSourceGetPrimaryImageIndex(source)))
        guard size.width > 0, size.height > 0 else { throw MacLensError.damaged }
        guard let target = format ?? PictureFormat(rawValue: type), writable.contains(target) else { throw MacLensError.cannotSave }
        return (target, type, size)
    }

    static func target(_ resize: BatchResize, _ size: CGSize) -> CGSize? {
        let scale: CGSize
        switch resize {
        case .percent(let percent) where percent > 0:
            scale = CGSize(width: percent / 100, height: percent / 100)
        case .width(let width) where width > 0:
            scale = CGSize(width: CGFloat(width) / size.width, height: CGFloat(width) / size.width)
        case .height(let height) where height > 0:
            scale = CGSize(width: CGFloat(height) / size.height, height: CGFloat(height) / size.height)
        case .size(let width, let height, keepsAspect: true) where width > 0 && height > 0:
            let fit = min(CGFloat(width) / size.width, CGFloat(height) / size.height)
            scale = CGSize(width: fit, height: fit)
        case .size(let width, let height, keepsAspect: false) where width > 0 && height > 0:
            return CGSize(width: width, height: height)
        default:
            return nil
        }
        return CGSize(width: max(1, (size.width * scale.width).rounded()), height: max(1, (size.height * scale.height).rounded()))
    }

    static func fits(_ size: CGSize) -> Bool {
        size.width >= 1 && size.height >= 1 && size.width * size.height <= CGFloat(RasterPicture.maxPixels)
    }

    static func backups(_ job: BatchJob) -> URL {
        job.outputFolder.appending(component: job.backupFolderName, directoryHint: .isDirectory)
    }

    static func valid(_ folder: String) -> Bool {
        !folder.isEmpty && folder != "." && folder != ".." && !folder.contains("/") && !folder.contains(":")
    }

    static func key(_ url: URL) -> String {
        url.standardizedFileURL.path(percentEncoded: false).lowercased()
    }

    static func name(_ base: String, _ ext: String, _ number: Int) -> String {
        (number == 1 ? base : "\(base) \(number)") + (ext.isEmpty ? "" : ".\(ext)")
    }

    static func pixels(_ size: CGSize) -> Int64 {
        Int64(size.width) * Int64(size.height) * 4
    }

    static func bytes(_ url: URL) -> Int64? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }
}

extension BatchResizer {
    static func write(_ item: Item, _ job: BatchJob, _ editor: PictureEditor) async -> Done {
        var lines: [BatchLine] = []
        var backedUp = false
        for output in item.outputs {
            let (failure, kept) = await write(output, item, compression: job.compression, backups: backups(job), editor: editor)
            backedUp = backedUp || kept
            let newBytes = failure == nil ? output.url.flatMap(bytes) : nil
            lines.append(BatchLine(source: item.source, output: output.url, thumbnailSet: output.set, oldBytes: item.oldBytes, newBytes: newBytes, failure: failure))
        }
        return Done(cost: item.cost, lines: lines, backedUp: backedUp)
    }

    static func write(
        _ output: Output, _ item: Item, compression: BatchCompression, backups: URL, editor: PictureEditor
    ) async -> (failure: MacLensError?, backedUp: Bool) {
        guard let url = output.url else { return (.cannotSave, false) }
        var edit = PictureEdit()
        edit.size = output.size
        edit.reencodes = item.reencodes
        let saved: SavedPicture
        do {
            saved = try await editor.save(.file(item.source), edit: edit, as: item.format, quality: item.quality, to: url)
        } catch {
            let failure = error as? MacLensError ?? .cannotSave
            let gone = failure == .cannotSave && !FileManager.default.fileExists(atPath: item.source.path(percentEncoded: false))
            return (gone ? .fileNotFound : failure, false)
        }
        if let backup = saved.backup {
            do {
                try keep(backup, in: backups)
            } catch {
                do {
                    try await editor.swapBack(saved)
                } catch let failure {
                    Self.log.error("Could not put an original back after its backup failed: \(String(describing: failure))")
                    rescue(backup, beside: url, editor: editor)
                }
                return (MacLensError(saving: error), false)
            }
        }
        guard compression != .none else { return (nil, saved.backup != nil) }
        do {
            if let intermediate = try await editor.optimize(url)?.backup { try? FileManager.default.removeItem(at: intermediate) }
        } catch MacLensError.unsupportedFormat {
        } catch {
            return (error as? MacLensError ?? .cannotSave, saved.backup != nil)
        }
        return (nil, saved.backup != nil)
    }

    static func rescue(_ backup: URL, beside url: URL, editor: PictureEditor) {
        guard FileManager.default.fileExists(atPath: backup.path(percentEncoded: false)) else { return }
        do {
            try keep(backup, in: url.deletingLastPathComponent())
            editor.keep(backup.deletingLastPathComponent())
        } catch {
            Self.log.error("Could not move an original out of its backup: \(String(describing: error))")
        }
    }

    static func keep(_ backup: URL, in folder: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = backup.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let target = folder.appending(component: name(base, backup.pathExtension, number))
            let path = target.path(percentEncoded: false)
            if renamex_np(backup.path(percentEncoded: false), path, UInt32(RENAME_EXCL)) == 0 { return }
            let code = errno
            if code != EEXIST {
                guard code == ENOTSUP || code == EINVAL else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
                if !manager.fileExists(atPath: path) {
                    do {
                        try manager.moveItem(at: backup, to: target)
                        return
                    } catch {
                        guard manager.fileExists(atPath: path) else { throw error }
                    }
                }
            }
            number += 1
        }
    }
}
