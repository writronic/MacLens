import Combine
import Foundation
import MacLensInterface

@MainActor
final class RecentsModel: ObservableObject {
    static let key = "recentFiles"

    @Published private(set) var list: RecentFiles
    @Published private(set) var kept: Bool
    private let defaults: UserDefaults
    private let note: (URL) -> Void
    private let clearSystem: () -> Void
    private var held: String?
    private var following: AnyCancellable?
    @Published private var refused: (document: URL?, entry: URL, forward: Bool)?

    init(defaults: UserDefaults, note: @escaping (URL) -> Void, clearSystem: @escaping () -> Void) {
        self.defaults = defaults
        self.note = note
        self.clearSystem = clearSystem
        list = RecentFiles(json: defaults.string(forKey: Self.key))
        kept = FileActionsOptions.keepsRecentFiles.read(defaults)
        if !kept { clear() }
        following = defaults.changes { [weak self] in self?.follow() }
    }

    var keeps: Bool { FileActionsOptions.keepsRecentFiles.read(defaults) }
    var visible: RecentFiles { keeps ? list : RecentFiles(entries: list.pinned) }

    func record(_ url: URL) {
        let skipped = held == url.standardizedFileURL.path
        held = nil
        refused = nil
        guard keeps else { return }
        var moved = false
        change {
            moved = !skipped && $0.record(url)
            return $0.markShown(url) || moved
        }
        if moved { note(url) }
    }

    func setPage(_ page: String, of url: URL) { change { $0.setPage(page, of: url) } }

    func hold(_ url: URL) { held = url.standardizedFileURL.path }

    func walkStart(from document: URL?, forward: Bool) -> URL? {
        guard let refused, refused.document == document, refused.forward == forward else { return document }
        let path = refused.entry.standardizedFileURL.path
        return visible.entries.contains { $0.url.path == path } ? refused.entry : document
    }

    func walkTarget(from document: URL?, forward: Bool) -> URL? {
        visible.neighbor(of: walkStart(from: document, forward: forward), forward: forward)
    }

    func refuse(_ entry: URL, at document: URL?, forward: Bool) {
        refused = (document, entry, forward)
        held = nil
    }

    func pin(_ url: URL) { change { $0.pin(url) } }

    func unpin(_ url: URL) { change { $0.unpin(url) } }

    func remove(_ url: URL) { change { $0.remove(url) } }

    func rename(_ renamed: [URL: URL]) { change { $0.rename(renamed) } }

    func clear() {
        refused = nil
        change { $0.clear() }
        clearSystem()
    }

    private func follow() {
        let now = keeps
        guard now != kept else { return }
        kept = now
        if !now { clear() }
    }

    @discardableResult
    private func change(_ edit: (inout RecentFiles) -> Bool) -> Bool {
        var next = list
        guard edit(&next) else { return false }
        list = next
        defaults.set(next.json, forKey: Self.key)
        return true
    }
}
