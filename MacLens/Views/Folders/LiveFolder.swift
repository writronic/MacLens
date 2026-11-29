import Foundation
import MacLensInterface
import os

struct HeldWatch {
    let subfolders: Bool
    let changes: AsyncStream<FolderChange>?
}

extension ViewerModel {
    private static let log = Logger(subsystem: "com.writronic.maclens", category: "folders")

    func refresh(renamed: [URL: URL], modified: Set<URL> = [], undo: (@MainActor (any Error) -> Void)? = nil) {
        guard folder != nil || folders.chosen != nil else { return }
        listChanges += 1
        folders.handOpened = folders.handOpened.map { FolderReconcile.moved($0, by: renamed) }
        history.rename(renamed)
        lastFolderChange = .files(renamed: renamed, modified: modified)
        pendingModified = Set(pendingModified.map { FolderReconcile.moved($0, by: renamed) }).union(modified)
        pendingRenamed = FolderReconcile.compose(pendingRenamed, then: renamed)
        refreshing?.cancel()
        if let chosen = folders.chosen { return refreshChosen(chosen.map { FolderReconcile.moved($0, by: renamed) }, undo: undo) }
        guard let folder else { return }
        let lister = lister
        let subfolders = includesSubfolders
        let order = listOrder(for: folder)
        refreshing = Task {
            let listed: [URL]
            do {
                listed = try await lister.items(in: folder, subfolders: subfolders, order: order)
            } catch {
                if !Task.isCancelled { Self.log.error("Could not list the shown folder again: \(String(describing: error), privacy: .public)") }
                if !Task.isCancelled, self.folder == folder { undo?(error) }
                return
            }
            guard !Task.isCancelled, self.folder == folder else { return }
            let shown = await keepingHandOpened(listed, order: order)
            guard !Task.isCancelled, self.folder == folder else { return }
            await place(shown)
        }
    }

    func keepingHandOpened(_ listed: [URL], order: FolderOrder) async -> [URL] {
        guard let opened = folders.handOpened else { return listed }
        let placed = await Self.placed(opened, in: listed, order: order)
        if placed.found { return placed.list }
        if await lister.exists(opened) { return placed.list }
        if !Task.isCancelled, files == [opened] {
            files = placed.list
            index = placed.position
        }
        return listed
    }

    @concurrent nonisolated static func placed(_ url: URL, in listed: [URL], order: FolderOrder) async -> (list: [URL], position: Int, found: Bool) {
        var list = listed
        let path = url.standardizedFileURL.path
        if let found = list.firstIndex(where: { $0.standardizedFileURL.path == path }) {
            list[found] = url
            return (list, found, true)
        }
        let name = url.lastPathComponent
        let before: ComparisonResult = order.ascending ? .orderedAscending : .orderedDescending
        let position = order.key == .name ? list.firstIndex { name.localizedStandardCompare($0.lastPathComponent) == before } ?? list.count : 0
        list.insert(url, at: position)
        return (list, position, false)
    }

    func refresh(renamedHere renamed: [URL: URL]) {
        fileActions.echoes.merge(renamed.map { ($0.key.standardizedFileURL.path, $0.value.standardizedFileURL.path) }) { $1 }
        refresh(renamed: renamed)
    }

    func settledRefresh() async {
        var seen: Task<Void, Never>?
        while let now = refreshing, now != seen {
            seen = now
            await now.value
        }
    }

    func holdWatch(of folder: URL) -> HeldWatch {
        HeldWatch(subfolders: includesSubfolders, changes: Task.isCancelled ? nil : newWatch(of: folder))
    }

    func watch(_ folder: URL, held: HeldWatch? = nil) {
        watching?.cancel()
        watching = nil
        guard let changes = held?.subfolders == includesSubfolders ? held?.changes : newWatch(of: folder) else { return }
        follow(changes)
    }

    func watchChosen(_ list: [URL]) {
        let parents = Set(list.map { $0.deletingLastPathComponent().standardizedFileURL.path })
        guard parents != folders.watchedParents else { return }
        folders.watchedParents = parents
        watching?.cancel()
        watching = nil
        do {
            let changes = try watcher.changes(among: list)
            follow(changes)
        } catch {
            Self.log.error("Could not watch the chosen files: \(String(describing: error), privacy: .public)")
        }
    }

    private func follow(_ changes: AsyncStream<FolderChange>) {
        watching = Task { [weak self] in
            for await change in changes {
                guard let self, !Task.isCancelled else { return }
                await self.apply(change)
            }
        }
    }

    private func newWatch(of folder: URL) -> AsyncStream<FolderChange>? {
        do {
            return try watcher.changes(in: folder, subfolders: includesSubfolders)
        } catch {
            Self.log.error("Could not watch the shown folder: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func apply(_ change: FolderChange) async {
        switch change {
        case .files(let renamed, let modified):
            let left = withoutEchoes(renamed, modified)
            refresh(renamed: left.renamed, modified: left.modified)
        case .attributes(let urls):
            lastAttributeChange = urls
        case .moved(let target):
            guard let old = folder else { return }
            seeds[target] = seeds.removeValue(forKey: old)
            folder = target
            watch(target)
            refresh(renamed: [old: target])
        case .gone:
            lastFolderChange = .gone
            loading?.cancel()
            dropRefresh()
            folders.chosen = nil
            files = []
            index = 0
            page = 0
            pageCount = 1
            folder = nil
            kept = []
            resetOrientation()
            content = .empty
            retitle()
            await cache.keep([], for: windows.id)
        }
    }

    private func withoutEchoes(_ renamed: [URL: URL], _ modified: Set<URL>) -> (renamed: [URL: URL], modified: Set<URL>) {
        var left = (renamed: renamed, modified: modified)
        for (old, new) in fileActions.echoes {
            let pair = left.renamed.first { $0.key.standardizedFileURL.path == old && $0.value.standardizedFileURL.path == new }
            let written = left.modified.filter { [old, new].contains($0.standardizedFileURL.path) }
            guard pair != nil || written.count == 2 else { continue }
            fileActions.echoes[old] = nil
            if let pair { left.renamed[pair.key] = nil }
            left.modified.subtract(written)
        }
        return left
    }

    func dropRefresh() {
        refreshing?.cancel()
        pendingRenamed = [:]
        pendingModified = []
        if !fileActions.echoes.isEmpty { fileActions.echoes = [:] }
    }

    func place(_ listed: [URL]) async {
        let echoes = await ownWriteEchoes(among: pendingModified.union(pendingRenamed.values))
        guard !Task.isCancelled else { return }
        let renamed = pendingRenamed
        let modified = pendingModified
        pendingRenamed = [:]
        pendingModified = []
        var forgetting = Set(renamed.keys).union(modified)
        let old = files.indices.contains(index) ? files[index] : nil
        let afterDelete = FoldersOptions.afterDelete.read(defaults)
        guard let target = FolderReconcile.index(in: listed, old: files, at: index, renamed: renamed, afterDelete: afterDelete) else {
            loading?.cancel()
            files = []
            index = 0
            page = 0
            pageCount = 1
            kept = []
            resetOrientation()
            content = folder.map { .emptyFolder(name: $0.lastPathComponent) } ?? .empty
            retitle()
            if !forgetting.isEmpty { await cache.forget(forgetting) }
            await cache.keep([], for: windows.id)
            return
        }
        let url = listed[target]
        files = listed
        index = target
        kept = Set(kept.map { FolderReconcile.moved($0, by: renamed) })
        guard let old, FolderReconcile.moved(old, by: renamed).path == url.path else {
            page = 0
            pageCount = 1
            resetOrientation()
            retitle()
            history.record(url)
            return show(forgetting: forgetting)
        }
        let isKey = renamed.keys.contains { $0.standardizedFileURL.path == old.path }
        let written = modified.contains { $0.path == url.path } || renamed.values.contains { $0.path == url.path }
        if !isKey, written {
            guard takeOwnWrite(url, among: echoes) else { return reload(forgetting: forgetting.union([old])) }
            forgetting = forgetting.filter { $0.path != url.path }
            lastAttributeChange = [url]
        }
        retitle()
        if old.path != url.path {
            guard case .picture(let decoded, let request) = content, decoded.isComplete, request.url.path == old.path else { return show(forgetting: forgetting) }
            showPicture(decoded, request: ImageRequest(url: url, page: request.page, fitting: request.fitting, colorSpace: request.colorSpace, dynamicRange: request.dynamicRange), fileSize: windows.facts?.fileSize, partner: windows.partner)
            if pageCount == 1, Self.mayHavePages(old), Self.mayHavePages(url), let preview = try? await cache.preview(url), !Task.isCancelled, showsFile(url) {
                pageCount = preview.pageCount
                retitle()
            }
        }
        if partnerOutOfStep(forgetting: forgetting) { return show(forgetting: forgetting) }
        let window = keptWindow()
        let urls = Set(window.map(\.url))
        guard urls != kept || !forgetting.isEmpty else { return }
        kept = urls
        if !forgetting.isEmpty { await cache.forget(forgetting) }
        await cache.keep(window, for: windows.id)
    }
}
