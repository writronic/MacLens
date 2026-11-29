import CryptoKit
import Darwin
import Dispatch
import Foundation
import MacLensInterface
import os

struct EngineInstaller: Sendable {
    typealias Report = @Sendable (VideoEngineState) -> Void

    struct Record: Codable, Equatable, Sendable {
        let version: String
        let build: Int
        let bytes: Int64
        let upstream: String?
        let libvlc: String?
    }

    static let manifestAddress = URL(string: "https://github.com/writronic/MacLens/releases/download/video-engine/manifest.json")!
    static let bundleName = "MacLensVideoEngine.bundle"
    static let recordName = "installed.json"
    static let loadFailedName = "load-failed"
    static let stagingPrefix = "Staging-"
    private static let manifestLimit = 65_536

    let configuration: URLSessionConfiguration
    let folder: URL
    var requirement = EngineVerifier.requirement
    var unpack: @Sendable (URL, URL) async throws -> Void = { try await EngineInstaller.ditto($0, into: $1) }
    var availableBytes: @Sendable (URL) -> Int64? = { EngineInstaller.availableBytes(at: $0) }

    private var bundle: URL { folder.appending(component: Self.bundleName, directoryHint: .isDirectory) }
    private var recordFile: URL { folder.appending(component: Self.recordName) }
    private var loadFailedFile: URL { folder.appending(component: Self.loadFailedName) }

    @concurrent
    func restingState() async -> VideoEngineState {
        sweepStaging()
        let manager = FileManager.default
        let hasBundle = manager.fileExists(atPath: bundle.path(percentEncoded: false))
        guard hasBundle || manager.fileExists(atPath: recordFile.path(percentEncoded: false)) else { return .notInstalled }
        guard hasBundle, let record = await record() else { return .damaged }
        return .installed(version: record.version, bytes: record.bytes, update: nil, needsRestart: nil, upToDate: false)
    }

    @concurrent
    func record() async -> Record? {
        (try? Data(contentsOf: recordFile)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    @concurrent
    func forgetRecord() async {
        try? FileManager.default.removeItem(at: recordFile)
    }

    @concurrent
    func loadFailed() async -> Bool {
        FileManager.default.fileExists(atPath: loadFailedFile.path(percentEncoded: false))
    }

    @concurrent
    func setLoadFailed(_ failed: Bool) async {
        if failed {
            try? Data().write(to: loadFailedFile)
        } else {
            try? FileManager.default.removeItem(at: loadFailedFile)
        }
    }

    @concurrent
    func readManifest() async throws(EngineStop) -> EngineManifest {
        var request = URLRequest(url: Self.manifestAddress)
        request.httpShouldHandleCookies = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        guard let (bytes, response) = try? await session.bytes(for: request), let status = (response as? HTTPURLResponse)?.statusCode else {
            throw EngineStop(.offline)
        }
        if status == 404 { throw EngineStop(.notPublished) }
        guard status == 200 else { throw EngineStop(.offline) }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < Self.manifestLimit else { throw EngineStop(.unreadableManifest) }
                data.append(byte)
            }
        } catch let stop as EngineStop {
            throw stop
        } catch {
            throw EngineStop(.offline)
        }
        return try EngineManifest.read(data)
    }

    @concurrent
    func install(_ manifest: EngineManifest, updating: Bool, report: @escaping Report) async throws -> Record {
        try makeRoom(for: manifest)
        report(.downloading(received: 0, total: manifest.size, updating: updating))
        let landed = try await fetch(manifest, updating: updating, report: report)
        let staging = folder.appending(component: Self.stagingPrefix + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: staging) }
        let zip = staging.appending(component: "engine.zip")
        let unpacked = staging.appending(component: "unpacked", directoryHint: .isDirectory)
        try Self.fileStep(.cannotInstall) {
            defer { try? FileManager.default.removeItem(at: landed.deletingLastPathComponent()) }
            try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: landed, to: zip)
        }
        report(.installing(updating: updating))
        guard Self.matches(zip, manifest) else { throw EngineStop(.damagedDownload) }
        try Task.checkCancellation()
        do {
            try await unpack(zip, unpacked)
        } catch {
            throw Self.stop(error, otherwise: .cannotInstall)
        }
        let candidate = try Self.onlyBundle(in: unpacked)
        guard await EngineVerifier.verify(candidate, against: requirement) else { throw EngineStop(.notVerified) }
        guard Bundle(url: candidate)?.object(forInfoDictionaryKey: "MacLensEngineAPI") as? Int == 1 else { throw EngineStop(.cannotInstall) }
        try Task.checkCancellation()
        return try swapIn(candidate, manifest)
    }

    @concurrent
    func removeAll() async throws(EngineStop) {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        try Self.fileStep(.cannotRemove) { try FileManager.default.removeItem(at: folder) }
    }

    private func sweepStaging() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        for name in names where name.hasPrefix(Self.stagingPrefix) {
            try? FileManager.default.removeItem(at: folder.appending(component: name, directoryHint: .isDirectory))
        }
    }

    private func makeRoom(for manifest: EngineManifest) throws(EngineStop) {
        try Self.fileStep(.cannotInstall) { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        if let available = availableBytes(folder), available < manifest.size + manifest.installedSize { throw EngineStop(.diskFull) }
    }

    private func fetch(_ manifest: EngineManifest, updating: Bool, report: Report) async throws(EngineStop) -> URL {
        let address = Self.manifestAddress.deletingLastPathComponent().appending(component: manifest.file)
        var landed: URL?
        do {
            for try await event in Downloader(configuration: configuration, limit: manifest.size).download(address) {
                switch event {
                case .progress(let fraction):
                    let received = fraction.map { Int64($0 * Double(manifest.size)) }
                    report(.downloading(received: received, total: manifest.size, updating: updating))
                case .finished(let file):
                    landed = file
                }
            }
        } catch MacLensError.tooLarge {
            throw EngineStop(.damagedDownload)
        } catch {
            throw Self.stop(error, otherwise: .interrupted)
        }
        guard let landed else { throw EngineStop(.interrupted) }
        return landed
    }

    private func swapIn(_ candidate: URL, _ manifest: EngineManifest) throws(EngineStop) -> Record {
        try Self.fileStep(.cannotInstall) {
            let manager = FileManager.default
            if manager.fileExists(atPath: bundle.path(percentEncoded: false)) {
                _ = try manager.replaceItemAt(bundle, withItemAt: candidate)
            } else {
                try manager.moveItem(at: candidate, to: bundle)
            }
            let record = Record(
                version: manifest.version, build: manifest.build, bytes: Self.bytesOnDisk(of: bundle),
                upstream: manifest.upstream, libvlc: manifest.libvlc
            )
            try JSONEncoder().encode(record).write(to: recordFile, options: .atomic)
            try? manager.removeItem(at: loadFailedFile)
            return record
        }
    }

    static func fileStep<Value>(_ failure: VideoEngineFailure, _ step: () throws -> Value) throws(EngineStop) -> Value {
        do {
            return try step()
        } catch {
            throw stop(error, otherwise: failure)
        }
    }

    private static func stop(_ error: any Error, otherwise failure: VideoEngineFailure) -> EngineStop {
        EngineStop(MacLensError(saving: error) == .diskFull ? .diskFull : failure)
    }

    private static func matches(_ zip: URL, _ manifest: EngineManifest) -> Bool {
        guard let size = (try? zip.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, Int64(size) == manifest.size,
              let handle = try? FileHandle(forReadingFrom: zip) else { return false }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == manifest.sha256.lowercased()
    }

    private static func onlyBundle(in unpacked: URL) throws(EngineStop) -> URL {
        let entries = try fileStep(.cannotInstall) { try FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil) }
        guard entries.count == 1, let only = entries.first, only.lastPathComponent == bundleName else { throw EngineStop(.cannotInstall) }
        return only
    }

    private static func bytesOnDisk(of bundle: URL) -> Int64 {
        let key = URLResourceKey.totalFileAllocatedSizeKey
        let files = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: [key])?.allObjects as? [URL] ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [key]))?.totalFileAllocatedSize ?? 0) }
    }

    private static func availableBytes(at folder: URL) -> Int64? {
        (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    static func ditto(_ zip: URL, into folder: URL) async throws {
        try await run(URL(filePath: "/usr/bin/ditto"), ["-x", "-k", zip.path(percentEncoded: false), folder.path(percentEncoded: false)])
    }

    @concurrent
    static func run(_ executable: URL, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        let said = OSAllocatedUnfairLock(initialState: Data())
        let drained = DispatchSemaphore(value: 0)
        errors.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                drained.signal()
            } else {
                said.withLock { if $0.count < 8192 { $0.append(chunk) } }
            }
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                process.terminationHandler = { ended in
                    if ended.terminationReason == .exit, ended.terminationStatus == 0 {
                        continuation.resume()
                        return
                    }
                    _ = drained.wait(timeout: .now() + 5)
                    let text = said.withLock { String(decoding: $0, as: UTF8.self) }
                    let noRoom = [ENOSPC, EDQUOT].contains { text.contains(String(cString: strerror($0))) }
                    continuation.resume(throwing: noRoom ? CocoaError(.fileWriteOutOfSpace) : EngineStop(.cannotInstall))
                }
                do {
                    try process.run()
                } catch {
                    errors.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
    }
}
