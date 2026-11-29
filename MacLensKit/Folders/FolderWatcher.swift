import CoreServices
import Darwin
import Foundation
import MacLensInterface
import os

public struct FolderWatcher: FolderWatching {
    public init() {}

    public func changes(in folder: URL, subfolders: Bool) throws -> AsyncStream<FolderChange> {
        let since = FSEventsGetCurrentEventId()
        let (raw, input) = AsyncStream.makeStream(of: [Event].self)
        let (output, out) = AsyncStream.makeStream(of: FolderChange.self)
        let stream = OSAllocatedUnfairLock(uncheckedState: FSEventStreamRef?.none)
        let task = Task {
            await Self.watch(folder, subfolders: subfolders, since: since, raw: raw, input: input, stream: stream, out: out)
        }
        out.onTermination = { _ in
            task.cancel()
            input.finish()
            Self.queue.async { Self.stop(stream) }
        }
        return output
    }

    public func changes(among files: [URL]) throws -> AsyncStream<FolderChange> {
        let since = FSEventsGetCurrentEventId()
        let (raw, input) = AsyncStream.makeStream(of: [Event].self)
        let (output, out) = AsyncStream.makeStream(of: FolderChange.self)
        let stream = OSAllocatedUnfairLock(uncheckedState: FSEventStreamRef?.none)
        let task = Task {
            await Self.watch(among: files, since: since, raw: raw, input: input, stream: stream, out: out)
        }
        out.onTermination = { _ in
            task.cancel()
            input.finish()
            Self.queue.async { Self.stop(stream) }
        }
        return output
    }
}

extension FolderWatcher {
    struct Event: Sendable {
        var path: String
        var flags: FSEventStreamEventFlags
        var id: UInt64?
    }

    final class Relay: Sendable {
        let input: AsyncStream<[Event]>.Continuation
        let last = OSAllocatedUnfairLock(initialState: FSEventStreamEventId(0))

        init(_ input: AsyncStream<[Event]>.Continuation) {
            self.input = input
        }

        func send(_ batch: [(event: Event, id: FSEventStreamEventId)]) {
            let fresh = last.withLock { last in
                let kept = batch.filter { $0.id == 0 || $0.id > last }.map { $0.event }
                last = max(last, batch.map { $0.id }.max() ?? 0)
                return kept
            }
            if !fresh.isEmpty { input.yield(fresh) }
        }
    }

    static let queue = DispatchQueue(label: "com.writronic.maclens.folders")
    static let log = Logger(subsystem: "com.writronic.maclens", category: "folders")
    static let rootChanged = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
    static let unmounted = FSEventStreamEventFlags(kFSEventStreamEventFlagUnmount)
    static let mustScan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
    static let renamed = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed)
    static let directory = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)
    static let changed = FSEventStreamEventFlags(
        kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed
            | kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemInodeMetaMod
    )
    static let attributed = FSEventStreamEventFlags(kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemFinderInfoMod)

    static func watch(
        _ folder: URL, subfolders: Bool, since: FSEventStreamEventId, raw: AsyncStream<[Event]>,
        input: AsyncStream<[Event]>.Continuation, stream: OSAllocatedUnfairLock<FSEventStreamRef?>,
        out: AsyncStream<FolderChange>.Continuation
    ) async {
        defer { out.finish() }
        guard let root = real(folder), let bookmark = try? folder.bookmarkData() else {
            if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
                log.error("Could not watch the shown folder")
            } else {
                out.yield(.gone)
            }
            return
        }
        guard start([root], since: since, relay: Relay(input), stream: stream) else {
            if !Task.isCancelled { log.error("Could not watch the shown folder") }
            return
        }
        let volume = unmount(of: root, input: input)
        defer { volume?.cancel() }
        guard real(folder) == root else {
            out.yield(Self.place(of: bookmark))
            return
        }
        for await batch in raw {
            if batch.contains(where: { $0.flags & unmounted != 0 && $0.path == root }) {
                out.yield(.gone)
                break
            }
            if batch.contains(where: { $0.flags & rootChanged != 0 }) {
                out.yield(Self.place(of: bookmark))
                break
            }
            for change in await Self.changes(of: batch, in: [root: folder], subfolders: subfolders) {
                out.yield(change)
            }
        }
    }

    static func watch(
        among files: [URL], since: FSEventStreamEventId, raw: AsyncStream<[Event]>,
        input: AsyncStream<[Event]>.Continuation, stream: OSAllocatedUnfairLock<FSEventStreamRef?>,
        out: AsyncStream<FolderChange>.Continuation
    ) async {
        defer { out.finish() }
        var roots: [String: URL] = [:]
        for parent in files.map({ $0.deletingLastPathComponent() }) {
            if let root = real(parent), roots[root] == nil { roots[root] = parent }
        }
        let all = roots
        let marks = roots.compactMapValues { try? $0.bookmarkData() }
        let devices = roots.keys.reduce(into: [String: dev_t]()) { found, root in
            var info = stat()
            if stat(root, &info) == 0 { found[root] = info.st_dev }
        }
        guard !roots.isEmpty, start(Array(roots.keys), since: since, relay: Relay(input), stream: stream) else {
            if !roots.isEmpty, !Task.isCancelled { log.error("Could not watch the folders of the chosen files") }
            return
        }
        let volumes = Dictionary(devices.map { ($0.value, $0.key) }) { first, _ in first }.values.compactMap { unmount(of: $0, input: input) }
        defer { volumes.forEach { $0.cancel() } }
        follow(roots.filter { real($0.value) != $0.key }, from: &roots, marks: marks, out: out)
        for await batch in raw {
            for change in await Self.changes(of: batch, in: roots, subfolders: false) {
                out.yield(change)
            }
            let ejected = Set(batch.filter { $0.flags & unmounted != 0 }.compactMap { devices[$0.path] })
            let moved = batch.contains { $0.flags & rootChanged != 0 }
            follow(
                roots.filter { root, parent in (moved && real(parent) != root) || devices[root].map { ejected.contains($0) } ?? false },
                from: &roots, marks: marks, out: out
            )
            let back = moved ? all.filter { roots[$0.key] == nil && real($0.value) == $0.key } : [:]
            guard !back.isEmpty else { continue }
            roots.merge(back) { kept, _ in kept }
            out.yield(.files(renamed: [:], modified: []))
        }
    }

    static func follow(_ lost: [String: URL], from roots: inout [String: URL], marks: [String: Data], out: AsyncStream<FolderChange>.Continuation) {
        guard !lost.isEmpty else { return }
        roots = roots.filter { lost[$0.key] == nil }
        let renamed = lost.reduce(into: [URL: URL]()) { pairs, entry in
            guard let mark = marks[entry.key], case let .moved(target) = place(of: mark), real(target) != entry.key else { return }
            pairs[entry.value] = target
        }
        out.yield(.files(renamed: renamed, modified: []))
    }

    static func real(_ folder: URL) -> String? {
        guard let path = realpath(folder.path(percentEncoded: false), nil) else { return nil }
        defer { free(path) }
        return String(cString: path)
    }

    static func start(_ roots: [String], since: FSEventStreamEventId, relay: Relay, stream: OSAllocatedUnfairLock<FSEventStreamRef?>) -> Bool {
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(relay).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<Relay>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<Relay>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        return stream.withLockUnchecked { slot in
            guard !Task.isCancelled else { return false }
            let created = withExtendedLifetime(relay) {
                FSEventStreamCreate(
                    nil,
                    { _, info, count, paths, flags, ids in
                        guard let info else { return }
                        let entries = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [[String: Any]] ?? []
                        let batch = entries.prefix(count).enumerated().map { index, entry in
                            (
                                event: Event(
                                    path: entry[kFSEventStreamEventExtendedDataPathKey as String] as? String ?? "",
                                    flags: flags[index],
                                    id: (entry[kFSEventStreamEventExtendedFileIDKey as String] as? NSNumber)?.uint64Value
                                ),
                                id: ids[index]
                            )
                        }
                        Unmanaged<Relay>.fromOpaque(info).takeUnretainedValue().send(batch)
                    },
                    &context,
                    roots as CFArray,
                    since,
                    0.1,
                    FSEventStreamCreateFlags(
                        kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                            | kFSEventStreamCreateFlagUseExtendedData | kFSEventStreamCreateFlagWatchRoot
                    )
                )
            }
            guard let created else { return false }
            slot = created
            FSEventStreamSetDispatchQueue(created, queue)
            guard FSEventStreamStart(created) else {
                release(&slot)
                return false
            }
            return true
        }
    }

    static func unmount(of root: String, input: AsyncStream<[Event]>.Continuation) -> DispatchSourceFileSystemObject? {
        let file = open(root, O_EVTONLY)
        guard file >= 0 else {
            log.error("Could not watch the volume of the shown folder")
            return nil
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: .revoke, queue: queue)
        source.setEventHandler { input.yield([Event(path: root, flags: unmounted, id: nil)]) }
        source.setCancelHandler { close(file) }
        source.resume()
        return source
    }

    static func stop(_ stream: OSAllocatedUnfairLock<FSEventStreamRef?>) {
        stream.withLockUnchecked { release(&$0) }
    }

    static func release(_ slot: inout FSEventStreamRef?) {
        guard let running = slot else { return }
        FSEventStreamStop(running)
        FSEventStreamInvalidate(running)
        FSEventStreamRelease(running)
        slot = nil
    }

    static func place(of bookmark: Data) -> FolderChange {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
        else { return .gone }
        var relation = FileManager.URLRelationship.other
        try? FileManager.default.getRelationship(&relation, of: .trashDirectory, in: [], toItemAt: url)
        return relation == .contains ? .gone : .moved(to: url)
    }

    static func changes(of batch: [Event], in roots: [String: URL], subfolders: Bool) async -> [FolderChange] {
        var relist = false
        var dropped = false
        var modified: Set<URL> = []
        var attributes: Set<URL> = []
        var moves: [UInt64: Set<URL>] = [:]
        var present: [URL: Bool] = [:]
        for event in batch {
            if event.flags & mustScan != 0 { relist = true; dropped = true }
            let isChange = event.flags & changed != 0
            guard isChange || event.flags & attributed != 0,
                  let root = roots.keys.first(where: { holds(event.path, in: $0, subfolders: subfolders) }), let folder = roots[root]
            else { continue }
            let relative = String(event.path.dropFirst(root.count + 1))
            let isFolder = event.flags & directory != 0
            let url = folder.appending(path: relative, directoryHint: isFolder ? .isDirectory : .notDirectory)
            let exists = present[url] ?? ((try? URL(filePath: event.path).resourceValues(forKeys: [.nameKey]))?.name == url.lastPathComponent)
            present[url] = exists
            guard isChange else {
                if exists, !isFolder { attributes.insert(url) }
                continue
            }
            relist = true
            if event.flags & renamed != 0, let id = event.id { moves[id, default: []].insert(url) }
            if exists, !isFolder { modified.insert(url) }
        }
        var found: [FolderChange] = []
        if relist {
            var pairs: [URL: URL] = [:]
            for urls in moves.values {
                let gone = urls.filter { present[$0] == false }
                let here = urls.subtracting(gone)
                if let old = gone.first, let new = here.first, gone.count == 1, here.count == 1 { pairs[old] = new }
            }
            if dropped {
                for folder in roots.values { modified.formUnion(files(in: folder, subfolders: subfolders)) }
            }
            await settle(modified)
            found.append(.files(renamed: pairs, modified: modified))
        }
        if !attributes.isEmpty { found.append(.attributes(attributes)) }
        return found
    }

    static func holds(_ path: String, in root: String, subfolders: Bool) -> Bool {
        guard path.hasPrefix(root + "/") else { return false }
        let parts = path.dropFirst(root.count + 1).split(separator: "/")
        return (subfolders || parts.count == 1) && !parts.contains { $0.hasPrefix(".") }
    }

    static func files(in folder: URL, subfolders: Bool) -> Set<URL> {
        var found: Set<URL> = []
        for url in (try? FolderLister.contents(of: folder)) ?? [] {
            let name = url.lastPathComponent
            if FolderLister.isPlainFolder(url) {
                if subfolders { found.formUnion(files(in: folder.appending(component: name, directoryHint: .isDirectory), subfolders: true)) }
            } else if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                found.insert(folder.appending(component: name, directoryHint: .notDirectory))
            }
        }
        return found
    }

    static func settle(_ files: Set<URL>) async {
        let end = ContinuousClock.now + .seconds(2)
        let regular = files.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        var waiting = Dictionary(uniqueKeysWithValues: regular.map { ($0, size(of: $0)) })
        while !waiting.isEmpty, ContinuousClock.now < end {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            waiting = waiting.reduce(into: [:]) { still, entry in
                let now = size(of: entry.key)
                if now == nil || now != entry.value, FileManager.default.fileExists(atPath: entry.key.path(percentEncoded: false)) {
                    still[entry.key] = now
                }
            }
        }
    }

    static func size(of url: URL) -> UInt64? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.seekToEnd()
    }
}
