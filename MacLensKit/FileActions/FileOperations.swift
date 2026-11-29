import AppKit
import Darwin
import Foundation
import MacLensInterface

public struct FileOperations: FileOperating {
    public init() {}

    public func trash(_ file: URL) async throws -> URL {
        try await Self.trashItem(file)
    }

    public func deleteImmediately(_ file: URL) async throws {
        try await Self.remove(file)
    }

    public func rename(_ file: URL, to name: String) async throws -> URL {
        try await Self.relocate(file, to: file.deletingLastPathComponent().appending(component: Self.checked(name)))
    }

    public func move(_ file: URL, to destination: URL) async throws {
        _ = try await Self.relocate(file, to: destination)
    }

    public func duplicate(_ file: URL) async throws -> URL {
        let copy: URL
        do {
            copy = try await Self.duplicateOnMain(file)
        } catch {
            let failure = MacLensError(changing: error)
            if failure == .diskFull { await Self.discardEmptyCopy(after: error, of: file) }
            throw failure
        }
        await Self.copySidecar(of: file, to: copy)
        return copy
    }

    public func contents(of file: URL) async throws -> Data {
        try await Self.read(file)
    }

    public func keepUntitled(_ data: Data, named name: String) async throws -> URL {
        try await Self.keep(data, named: Self.checked(name))
    }

    public func add(_ data: Data, named name: String, to folder: URL) async throws -> URL {
        try await Self.write(data, named: Self.checked(name), into: folder)
    }

    static func checked(_ name: String) throws -> String {
        guard !["", ".", ".."].contains(name), !name.contains("/"), !name.contains(":") else { throw MacLensError.nameInvalid }
        return name
    }

    static let untitled = FileManager.default.temporaryDirectory
        .appending(path: "com.writronic.maclens/Untitled", directoryHint: .isDirectory)

    static func run(in root: URL = untitled) -> URL {
        root.appending(path: "\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)
    }

    static func untitledFolder(in root: URL = untitled) throws -> URL {
        let folder = run(in: root).appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    public static func removeUntitled() {
        removeUntitled(in: untitled)
    }

    static func removeUntitled(in root: URL) {
        try? FileManager.default.removeItem(at: run(in: root))
    }

    public static func holdsUntitled(_ url: URL) -> Bool {
        holdsUntitled(url, in: untitled)
    }

    static func holdsUntitled(_ url: URL, in root: URL) -> Bool {
        let folder = root.resolvingSymlinksInPath().pathComponents
        let parts = url.resolvingSymlinksInPath().pathComponents
        return parts.count > folder.count && parts.starts(with: folder)
    }

    public static func removeUntitledLeftovers() async {
        await removeUntitledLeftovers(in: untitled)
    }

    @concurrent
    static func removeUntitledLeftovers(in root: URL) async {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for item in items where ended(item.lastPathComponent) {
            try? FileManager.default.removeItem(at: item)
        }
    }

    private static func ended(_ name: String) -> Bool {
        guard let pid = pid_t(name), pid > 0 else { return false }
        return kill(pid, 0) != 0 && errno == ESRCH
    }

    @concurrent
    private static func trashItem(_ file: URL) async throws -> URL {
        let sidecar = MetadataWriter.existingSidecar(of: file)
        var place: NSURL?
        do {
            try FileManager.default.trashItem(at: file, resultingItemURL: &place)
        } catch {
            throw MacLensError(trashing: error)
        }
        guard let place else { throw MacLensError.cannotTrash }
        if let sidecar { try? FileManager.default.moveItem(at: sidecar, to: MetadataWriter.sidecar(of: place as URL)) }
        return place as URL
    }

    @concurrent
    private static func remove(_ file: URL) async throws {
        let sidecar = MetadataWriter.existingSidecar(of: file)
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            throw MacLensError(changing: error)
        }
        if let sidecar { try? FileManager.default.removeItem(at: sidecar) }
    }

    @concurrent
    private static func relocate(_ file: URL, to destination: URL) async throws -> URL {
        if file.lastPathComponent == destination.lastPathComponent, isSameItem(file, destination) { return destination }
        let sidecar = MetadataWriter.existingSidecar(of: file)
        let pair = MetadataWriter.sidecar(of: destination)
        if let sidecar, FileManager.default.fileExists(atPath: pair.path(percentEncoded: false)), !isSameItem(sidecar, pair) {
            throw MacLensError.nameTaken
        }
        do {
            try FileManager.default.moveItem(at: file, to: destination)
        } catch {
            throw MacLensError(changing: error)
        }
        guard let sidecar, sidecar.path(percentEncoded: false) != pair.path(percentEncoded: false) else { return destination }
        do {
            try FileManager.default.moveItem(at: sidecar, to: pair)
        } catch {
            try? FileManager.default.moveItem(at: destination, to: file)
            throw MacLensError(changing: error)
        }
        return destination
    }

    private static func isSameItem(_ one: URL, _ other: URL) -> Bool {
        guard let first = identifier(one), let second = identifier(other) else { return false }
        return first.isEqual(second)
    }

    private static func identifier(_ url: URL) -> (any NSObjectProtocol)? {
        var url = url
        url.removeAllCachedResourceValues()
        return try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    }

    @MainActor
    private static func duplicateOnMain(_ file: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.duplicate([file]) { copies, error in
                if error == nil, copies.count == 1, let copy = copies.values.first {
                    continuation.resume(returning: copy)
                } else {
                    continuation.resume(throwing: error ?? MacLensError.cannotChangeFile)
                }
            }
        }
    }

    @concurrent
    static func discardEmptyCopy(after error: any Error, of file: URL) async {
        let failure = error as NSError
        let folder = file.deletingLastPathComponent().resolvingSymlinksInPath().path(percentEncoded: false)
        let named = ([failure] + failure.underlyingErrors.map { $0 as NSError }).compactMap { $0.userInfo["NSDestinationFilePath"] as? String }
        for path in named {
            let stray = URL(filePath: path)
            guard stray.lastPathComponent != file.lastPathComponent,
                  stray.deletingLastPathComponent().resolvingSymlinksInPath().path(percentEncoded: false) == folder,
                  let values = try? stray.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, values.fileSize == 0 else { continue }
            try? FileManager.default.removeItem(at: stray)
        }
    }

    @concurrent
    private static func copySidecar(of file: URL, to copy: URL) async {
        guard let sidecar = MetadataWriter.existingSidecar(of: file) else { return }
        try? FileManager.default.copyItem(at: sidecar, to: MetadataWriter.sidecar(of: copy))
    }

    @concurrent
    private static func read(_ file: URL) async throws -> Data {
        do {
            return try Data(contentsOf: file)
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotOpen)
        }
    }

    @concurrent
    private static func keep(_ data: Data, named name: String) async throws -> URL {
        do {
            let file = try untitledFolder().appending(component: name)
            try data.write(to: file)
            return file
        } catch {
            throw MacLensError(changing: error)
        }
    }

    @concurrent
    private static func write(_ data: Data, named name: String, into folder: URL) async throws -> URL {
        let stem = (name as NSString).deletingPathExtension
        let suffix = (name as NSString).pathExtension
        var number = 1
        while true {
            let candidate = number == 1 ? name : suffix.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(suffix)"
            let file = folder.appending(component: candidate)
            do {
                try data.write(to: file, options: .withoutOverwriting)
                return file
            } catch CocoaError.fileWriteFileExists {
                number += 1
            } catch {
                throw MacLensError(changing: error)
            }
        }
    }
}
