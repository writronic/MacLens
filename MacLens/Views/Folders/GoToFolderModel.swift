import AppKit
import Combine
import Foundation

@MainActor
final class GoToFolderModel: ObservableObject {
    @Published var text = "" {
        didSet { if text != oldValue { edited() } }
    }
    @Published private(set) var rows: [URL] = []
    @Published private(set) var selected: Int?
    @Published private(set) var missing: String?
    private(set) weak var viewer: ViewerModel?
    private(set) var listing: Task<Void, Never>?
    private(set) var submitting: Task<Void, Never>?
    weak var field: NSTextField?
    var closePanel: () -> Void = {}
    private var listedFolder: URL?
    private var children: [URL] = []
    private var folded = FindMatch.Index(names: [])
    private var leaf = ""

    func retarget(to viewer: ViewerModel) {
        guard viewer !== self.viewer else { return }
        self.viewer = viewer
        listedFolder = nil
        edited()
    }

    func submit() {
        guard let viewer else { return close() }
        let target = selected.map { rows[$0].path } ?? text
        guard !target.allSatisfy(\.isWhitespace) else { return }
        submitting?.cancel()
        submitting = Task { [weak self] in
            let press = viewer.presses
            let opened = await viewer.open(path: target)
            guard let self, !Task.isCancelled else { return }
            if opened { close() } else if press == viewer.presses { missing = target }
        }
    }

    func escape() {
        if text.isEmpty { close() } else { text = "" }
    }

    func moveSelection(by delta: Int) {
        if let selected {
            self.selected = min(max(selected + delta, 0), rows.count - 1)
        } else if delta > 0, !rows.isEmpty {
            selected = 0
        }
    }

    func select(_ row: Int) {
        selected = row
    }

    func openRow(_ row: Int) {
        selected = row
        submit()
    }

    func complete() -> Bool {
        guard let row = selected.map({ rows[$0] }) ?? rows.first else { return false }
        text = GoToPath.completed(text, with: row)
        return true
    }

    var completion: String { Self.completion(typed: text, rows: rows, selected: selected) }

    nonisolated static func completion(typed: String, rows: [URL], selected: Int?) -> String {
        guard selected == 0, let row = rows.first else { return "" }
        let name = row.lastPathComponent
        let leaf = typed.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        guard !leaf.isEmpty, let match = name.range(of: leaf, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) else { return "" }
        return String(name[match.upperBound...])
    }

    func close() {
        submitting?.cancel()
        text = ""
        field?.stringValue = ""
        closePanel()
    }

    private func edited() {
        missing = nil
        submitting?.cancel()
        guard let viewer, !text.allSatisfy(\.isWhitespace) else {
            listing?.cancel()
            listedFolder = nil
            keep([], FindMatch.Index(names: []))
            return
        }
        let split = GoToPath.parentAndPrefix(of: text, relativeTo: viewer.folderURL)
        leaf = split.leaf
        guard split.folder != listedFolder else { return filter() }
        listedFolder = split.folder
        keep([], FindMatch.Index(names: []))
        listing?.cancel()
        let typed = text
        listing = Task { [weak self] in
            let found = await viewer.children(ofParentOf: typed)
            let names = await FindMatch.index(found)
            guard let self, !Task.isCancelled else { return }
            keep(found, names)
        }
    }

    private func keep(_ found: [URL], _ names: FindMatch.Index) {
        children = found
        folded = names
        filter()
    }

    private func filter() {
        rows = GoToPath.rows(for: leaf, in: children, folded: folded)
        selected = rows.isEmpty || leaf.isEmpty ? nil : 0
    }
}
