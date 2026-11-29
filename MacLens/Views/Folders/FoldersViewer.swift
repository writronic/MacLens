import AppKit
import Foundation
import MacLensInterface
import os

struct FoldersViewerState {
    var searching = false
    var handOpened: URL?
    var chosen: [URL]?
    var chosenSeed: UInt64?
    var resorting = false
    var watchedParents: Set<String> = []
    var opensTyped: @MainActor (String) async -> Bool = { _ in false }
    var presentsGoToFolder: @MainActor (ViewerModel) -> Void = { GoToFolderPanel.shared.show(for: $0) }
    var presentsGoToItem: @MainActor (ViewerModel) -> Void = { model in
        NumberPanel.shared.show(title: String(localized: "Go to Item", table: "Folders"), text: model.itemNumberText) { [weak model] in
            model?.goToItem(typed: $0) ?? false
        }
    }
}

extension ViewerModel {
    private static let goToLog = Logger(subsystem: "com.writronic.maclens", category: "folders")

    var searching: Bool { folders.searching }

    func setSearching(_ on: Bool) {
        if on != folders.searching { folders.searching = on }
    }

    var canJump: Bool { !searching && !files.isEmpty }

    var canStep: Bool { !searching && folderURL != nil }

    var canRandomItem: Bool { canJump && files.count > 1 }

    func randomItem() {
        guard canRandomItem else { return }
        let other = Int.random(in: 0 ..< files.count - 1)
        go(to: other < index ? other : other + 1, forward: true)
    }

    var canGoToItem: Bool { canJump && files.count > 1 && !isCropping }

    var itemNumberText: String { NumberPanel.numbers(in: .current).string(from: NSNumber(value: index + 1)) ?? String(index + 1) }

    func goToItem() {
        guard canGoToItem else { return }
        folders.presentsGoToItem(self)
    }

    func goToItem(typed text: String, locale: Locale = .current) -> Bool {
        guard !isCropping, let number = NumberPanel.numbers(in: locale).number(from: text)?.intValue, number >= 1, number <= files.count else {
            beep()
            return false
        }
        show(position: number)
        return true
    }

    var canGoBack: Bool { !searching && history.canGoBack }

    var canGoForward: Bool { !searching && history.canGoForward }

    func nextFolder() {
        if !editsText(#selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:))) { step(forward: true) }
    }

    func previousFolder() {
        if !editsText(#selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:))) { step(forward: false) }
    }

    private func step(forward: Bool) {
        let shown = files.indices.contains(index) ? files[index].deletingLastPathComponent() : folder
        guard canStep, let start = inArchive ? folderURL : shown else { return }
        presses += 1
        stepping?.cancel()
        let lister = lister
        let subfolders = includesSubfolders
        stepping = Task {
            let found: URL?
            do {
                if forward {
                    found = try await lister.nextFolder(after: start, subfolders: subfolders)
                } else {
                    found = try await lister.previousFolder(before: start, subfolders: subfolders)
                }
            } catch {
                fail(.folder, start, error)
                return
            }
            guard !Task.isCancelled else { return }
            guard let found else { return beep() }
            open(found)
        }
    }

    func goToFolder() {
        folders.presentsGoToFolder(self)
    }

    func open(path text: String) async -> Bool {
        stepping?.cancel()
        let press = presses
        let url = GoToPath.url(for: text, relativeTo: folderURL)
        let found = await lister.exists(url)
        guard !Task.isCancelled, press == presses else { return false }
        guard found else { return await folders.opensTyped(text) }
        let target = await lister.isFolder(url) ? URL(filePath: url.path, directoryHint: .isDirectory) : url
        guard !Task.isCancelled, press == presses else { return false }
        open(target)
        return true
    }

    func children(ofParentOf text: String) async -> [URL] {
        let parent = GoToPath.parentAndPrefix(of: text, relativeTo: folderURL).folder
        do {
            return try await lister.children(of: parent)
        } catch {
            Self.goToLog.debug("No rows under \(parent.path, privacy: .private): \(String(describing: error), privacy: .public)")
            return []
        }
    }

    func followStoredSubfolders() {
        guard defaults.object(forKey: FoldersOptions.includesSubfolders.key) != nil else { return }
        setIncludesSubfolders(FoldersOptions.includesSubfolders.read(defaults))
    }

    func setIncludesSubfolders(_ on: Bool) {
        guard on != includesSubfolders else { return }
        let before = folder
        includesSubfolders = on
        defaults.set(on, forKey: FoldersOptions.includesSubfolders.key)
        guard let before else { return }
        let root = on || !files.indices.contains(index) ? before : files[index].deletingLastPathComponent()
        folder = root
        if folders.handOpened?.deletingLastPathComponent().standardizedFileURL.path != root.standardizedFileURL.path { folders.handOpened = nil }
        watch(root)
        refreshing?.cancel()
        let lister = lister
        let order = listOrder(for: root)
        refreshing = Task {
            let listed: [URL]
            do {
                listed = try await lister.items(in: root, subfolders: on, order: order)
            } catch {
                guard !Task.isCancelled, self.folder == root else { return }
                includesSubfolders = !on
                defaults.set(!on, forKey: FoldersOptions.includesSubfolders.key)
                folder = before
                watch(before)
                fail(.folder, root, error)
                return
            }
            guard !Task.isCancelled, self.folder == root else { return }
            if on { remember(root) }
            let shown = await keepingHandOpened(listed, order: order)
            guard !Task.isCancelled, self.folder == root else { return }
            await place(shown)
        }
    }

    var canSort: Bool { folder != nil || inArchive || folders.chosen != nil }

    func canSort(by key: SortKey) -> Bool { canSort && !(inArchive && key == .dateLastOpened) }

    func sort(by key: SortKey) {
        guard canSort(by: key) else { return }
        let undo = undoingSort()
        order.key = key
        defaults.set(key.rawValue, forKey: FoldersOptions.sortKey.key)
        if key == .random {
            if let root = folder ?? archiveURL { seeds[root] = .random(in: .min ... .max) } else { folders.chosenSeed = .random(in: .min ... .max) }
        }
        reorder(undo)
    }

    func sort(ascending: Bool) {
        guard canSort else { return }
        let undo = undoingSort()
        order.ascending = ascending
        defaults.set(ascending, forKey: FoldersOptions.sortAscending.key)
        reorder(undo)
    }

    private func reorder(_ undo: @escaping @MainActor (any Error) -> Void) {
        if inArchive { return resortArchive() }
        folders.resorting = folders.chosen != nil
        refresh(renamed: [:], undo: undo)
    }

    private func undoingSort() -> @MainActor (any Error) -> Void {
        let (order, seeds, chosenSeed) = (self.order, self.seeds, folders.chosenSeed)
        return { [self] error in
            self.order = order
            self.seeds = seeds
            folders.chosenSeed = chosenSeed
            folders.resorting = false
            defaults.set(order.key.rawValue, forKey: FoldersOptions.sortKey.key)
            defaults.set(order.ascending, forKey: FoldersOptions.sortAscending.key)
            if let folder {
                fail(.folder, folder, error)
            } else if folders.chosen != nil, let shown = current {
                fail(.folder, shown.deletingLastPathComponent(), error)
            }
        }
    }

    func listOrder(for root: URL) -> FolderOrder {
        guard order.key == .random else { return order }
        let seed = seeds[root] ?? .random(in: .min ... .max)
        seeds[root] = seed
        return FolderOrder(key: order.key, ascending: order.ascending, seed: seed)
    }

    func remember(_ root: URL) {
        defaults.set(root.path, forKey: FoldersOptions.lastRoot.key)
    }

    func root(of url: URL) -> URL {
        let parent = url.deletingLastPathComponent()
        guard includesSubfolders else { return parent }
        let remembered = FoldersOptions.lastRoot.read(defaults)
        guard !remembered.isEmpty else { return parent }
        let tree = URL(filePath: remembered, directoryHint: .isDirectory)
        return url.standardizedFileURL.pathComponents.starts(with: tree.standardizedFileURL.pathComponents) ? tree : parent
    }
}
