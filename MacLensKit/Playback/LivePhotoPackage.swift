import CryptoKit
import Foundation
import MacLensInterface

actor LivePhotoPackage {
    enum Part {
        case still
        case movie

        fileprivate func entry(in listing: ArchiveFile.Listing) -> ArchiveFile.Entry? {
            let extensions: Set<String> = self == .still ? ["heic", "heif", "jpg", "jpeg"] : ["mov", "mp4"]
            return listing.entries
                .filter { entry in
                    let names = entry.path.split(separator: "/")
                    return entry.isRegular && !names.contains("__MACOSX") && !(names.last?.hasPrefix("._") ?? true)
                        && extensions.contains(URL(filePath: entry.path).pathExtension.lowercased())
                }
                .min { $0.path < $1.path }
        }
    }

    private struct Unpack {
        let id: UUID
        let task: Task<URL?, any Error>
        var waiters: Int
    }

    static let shared = LivePhotoPackage()
    static let kept = 16
    static let stillLimit = 512 << 20

    private var running: [URL: Unpack] = [:]
    private var unpacked: [URL: URL] = [:]
    private var order: [URL] = []

    @concurrent
    static func stillData(of package: URL) async throws -> Data? {
        try ImageLoader.check(package)
        do {
            let archive = ArchiveFile(package)
            let listing = try archive.list()
            guard let entry = Part.still.entry(in: listing) else { return nil }
            try Task.checkCancellation()
            return try archive.data(at: entry.position, limit: stillLimit)
        } catch {
            throw mapped(error)
        }
    }

    func link(of package: URL, in folder: URL) async throws -> URL? {
        try Task.checkCancellation()
        let place = try Self.place(of: package, in: folder)
        var failure: any Error = MacLensError.cannotOpen
        for _ in 0..<2 {
            let found = try await file(place, package)
            try Task.checkCancellation()
            guard let file = found else { return nil }
            let link = folder.appending(path: UUID().uuidString).appendingPathExtension(file.pathExtension.lowercased())
            do {
                try FileManager.default.linkItem(at: file, to: link)
                return link
            } catch {
                failure = error
                drop(place)
            }
        }
        throw Self.linking(failure)
    }

    private func file(_ place: URL, _ package: URL) async throws -> URL? {
        while true {
            if let done = unpacked[place] {
                order.removeAll { $0 == place }
                order.append(place)
                return done
            }
            if let unpack = running[place] {
                if unpack.waiters > 0 { return try await wait(place, unpack) }
                _ = await unpack.task.result
                continue
            }
            let unpack = Unpack(id: UUID(), task: Task { try await Self.unpack(package, into: place) }, waiters: 0)
            running[place] = unpack
            return try await wait(place, unpack)
        }
    }

    private func wait(_ place: URL, _ unpack: Unpack) async throws -> URL? {
        running[place]?.waiters += 1
        let result = await withTaskCancellationHandler {
            await unpack.task.result
        } onCancel: {
            Task { await self.leave(place, unpack.id) }
        }
        if running[place]?.id == unpack.id {
            let alone = (running[place]?.waiters ?? 0) <= 1
            running[place] = nil
            if case .success(let file?) = result {
                if Task.isCancelled && alone { try? FileManager.default.removeItem(at: place) } else { keep(place, file) }
            }
        }
        return try result.get()
    }

    private func leave(_ place: URL, _ id: UUID) {
        guard running[place]?.id == id else { return }
        running[place]?.waiters -= 1
        if running[place]?.waiters == 0 { running[place]?.task.cancel() }
    }

    private func keep(_ place: URL, _ file: URL) {
        unpacked[place] = file
        order.append(place)
        while order.count > Self.kept { drop(order[0]) }
    }

    private func drop(_ place: URL) {
        unpacked[place] = nil
        order.removeAll { $0 == place }
        try? FileManager.default.removeItem(at: place)
    }

    private static func place(of package: URL, in folder: URL) throws -> URL {
        try ImageLoader.check(package)
        var fresh = package
        fresh.removeAllCachedResourceValues()
        let values: URLResourceValues
        do {
            values = try fresh.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotOpen)
        }
        let stamp = "\(package.standardizedFileURL.path(percentEncoded: false))\n\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)\n\(values.fileSize ?? 0)"
        let key = SHA256.hash(data: Data(stamp.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: "livp-\(key)-movie", directoryHint: .isDirectory)
    }

    @concurrent
    private static func unpack(_ package: URL, into place: URL) async throws -> URL? {
        try? FileManager.default.removeItem(at: place)
        do {
            let archive = ArchiveFile(package)
            let listing = try archive.list()
            guard let entry = Part.movie.entry(in: listing) else { return nil }
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let file = place.appending(component: "movie").appendingPathExtension(URL(filePath: entry.path).pathExtension.lowercased())
            var written: Result<URL, ArchiveFailure>?
            try archive.read([entry.position: file]) { written = $1 }
            try Task.checkCancellation()
            guard case .success(let url)? = written else { throw ArchiveFailure.damaged }
            return url
        } catch {
            try? FileManager.default.removeItem(at: place)
            throw mapped(error)
        }
    }

    static func mapped(_ error: any Error) -> any Error {
        if error is CancellationError || error is MacLensError { return error }
        if let failure = error as? ArchiveFailure { return failure == .noSpace ? MacLensError.diskFull : MacLensError.damaged }
        return MacLensError(writing: error) == .diskFull ? MacLensError.diskFull : MacLensError(mapping: error, otherwise: .cannotOpen)
    }

    static func linking(_ error: any Error) -> MacLensError {
        MacLensError(writing: error) == .diskFull ? .diskFull : .cannotOpen
    }
}
