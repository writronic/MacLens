import Foundation
import MacLensInterface
import os

extension ViewerModel {
    private static let chosenLog = Logger(subsystem: "com.writronic.maclens", category: "folders")

    func open(_ urls: [URL], elsewhere: @escaping @MainActor ([URL]) -> Void) {
        guard !urls.isEmpty, !asksToLeave({ self.open(urls, elsewhere: elsewhere) }) else { return }
        beginOpen()
        startOpening {
            let (pictures, others) = await self.split(urls)
            guard !Task.isCancelled else { return }
            if pictures.count > 1 {
                elsewhere(others)
                self.showChosen(pictures)
            } else if let one = pictures.first {
                elsewhere(others)
                await self.load(one)
            } else if let first = others.first {
                elsewhere(Array(others.dropFirst()))
                await self.load(first)
            }
        }
    }

    func add(_ urls: [URL], elsewhere: @escaping @MainActor ([URL]) -> Void) {
        guard !urls.isEmpty else { return }
        let press = presses
        Task {
            let (pictures, others) = await split(urls)
            if let opened = folders.handOpened, files == [opened] { await opening?.value }
            let listed = folders.chosen != nil || folder != nil && !files.isEmpty
            guard listed, !pictures.isEmpty || folders.chosen != nil else { return open(urls, elsewhere: elsewhere) }
            elsewhere(others)
            guard !pictures.isEmpty, !asksToLeave({ self.append(pictures, press: press) }) else { return }
            append(pictures, press: press)
        }
    }

    private func append(_ pictures: [URL], press: Int) {
        let chosen = folders.chosen ?? files
        let known = Set(chosen.map(\.standardizedFileURL.path))
        let fresh = pictures.filter { !known.contains($0.standardizedFileURL.path) }
        if !fresh.isEmpty {
            if folders.chosen == nil {
                folder = nil
                folders.handOpened = nil
                folders.watchedParents = []
                folders.chosenSeed = nil
                folders.resorting = false
            }
            folders.chosen = chosen + fresh
            refresh(renamed: [:])
        }
        guard let target = fresh.first ?? pictures.first(where: { !showsFile($0) }) else { return }
        let path = target.standardizedFileURL.path
        Task {
            await settledRefresh()
            guard press == presses, let found = files.firstIndex(where: { $0.standardizedFileURL.path == path }) else { return }
            go(to: found, forward: found > index)
        }
    }

    func lists(_ urls: [URL]) -> Bool {
        guard let chosen = folders.chosen else { return false }
        return Set(chosen.map(\.standardizedFileURL.path)) == Set(urls.map(\.standardizedFileURL.path))
    }

    private func split(_ urls: [URL]) async -> (pictures: [URL], others: [URL]) {
        var pictures: [URL] = []
        var others: [URL] = []
        var seen: Set<String> = []
        for url in urls where seen.insert(url.standardizedFileURL.path).inserted {
            if await lister.isFolder(url) || reader.isArchive(url) { others.append(url) } else { pictures.append(url) }
        }
        return (pictures, others)
    }

    func showChosen(_ pictures: [URL]) {
        loading?.cancel()
        unfinishedLoad = nil
        watching?.cancel()
        watching = nil
        dropRefresh()
        folders.handOpened = nil
        if isUntitled { fileActions.untitled = nil }
        leaveArchive()
        folders.chosenSeed = nil
        folders.resorting = false
        folders.watchedParents = []
        folders.chosen = pictures
        watchChosen(pictures)
        files = pictures
        index = 0
        page = 0
        pageCount = 1
        forward = true
        folder = nil
        resetOrientation()
        history.record(pictures[0])
        show()
        retitle()
    }

    func refreshChosen(_ mapped: [URL], undo: (@MainActor (any Error) -> Void)? = nil) {
        var seen: Set<String> = []
        let list = mapped.filter { seen.insert($0.standardizedFileURL.path).inserted }
        folders.chosen = list
        watchChosen(list)
        let lister = lister
        let ordering = folders.resorting ? chosenOrder() : nil
        refreshing = Task {
            var sorted = list
            if let ordering {
                do {
                    sorted = try await lister.ordered(list, by: ordering)
                } catch {
                    guard !Task.isCancelled, folders.chosen == list else { return }
                    Self.chosenLog.error("Could not sort the chosen files: \(String(describing: error), privacy: .public)")
                    folders.resorting = false
                    undo?(error)
                    return
                }
            }
            var listed: [URL] = []
            for url in sorted {
                if await lister.exists(url) { listed.append(url) }
            }
            guard !Task.isCancelled, folders.chosen == list else { return }
            if ordering != nil {
                folders.chosen = sorted
                folders.resorting = false
            }
            await place(listed)
        }
    }

    func expectMove(_ from: URL, to: URL) {
        let parents = [from, to].map { $0.deletingLastPathComponent().standardizedFileURL.path }
        guard folders.chosen != nil, folders.watchedParents.isSuperset(of: parents) else { return }
        fileActions.echoes[from.standardizedFileURL.path] = to.standardizedFileURL.path
    }

    private func chosenOrder() -> FolderOrder {
        guard order.key == .random else { return order }
        let seed = folders.chosenSeed ?? .random(in: .min ... .max)
        folders.chosenSeed = seed
        return FolderOrder(key: .random, ascending: order.ascending, seed: seed)
    }

    func adopt(_ url: URL) {
        guard var chosen = folders.chosen else { return open(url) }
        let path = url.standardizedFileURL.path
        if !chosen.contains(where: { $0.standardizedFileURL.path == path }) {
            let shown = current?.standardizedFileURL.path
            let after = chosen.firstIndex { $0.standardizedFileURL.path == shown }
            chosen.insert(url, at: after.map { $0 + 1 } ?? chosen.count)
            folders.chosen = chosen
        }
        opening?.cancel()
        refresh(renamed: [:])
        let press = presses
        opening = Task {
            await settledRefresh()
            guard !Task.isCancelled, press == presses, let found = files.firstIndex(where: { $0.standardizedFileURL.path == path }) else { return }
            go(to: found, forward: found > index)
        }
    }
}
