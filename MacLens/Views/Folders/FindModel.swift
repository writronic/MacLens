import AppKit
import Combine
import Foundation
import os

enum FindFocus {
    private static let log = Logger(subsystem: "com.writronic.maclens", category: "find")
    private static let collapsed = "find-collapsed"

    static func collapse(_ item: NSToolbarItem?) {
        guard let item = item as? NSSearchToolbarItem, !item.searchField.constraints.contains(where: { $0.identifier == collapsed }) else { return }
        let cap = item.searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 0)
        cap.priority = .defaultLow
        cap.identifier = collapsed
        cap.isActive = true
    }

    static func begin(in window: NSWindow?) {
        guard let window else { return }
        window.toolbar?.isVisible = true
        let items = window.toolbar?.items ?? []
        if let item = items.lazy.compactMap({ $0 as? NSSearchToolbarItem }).first {
            item.beginSearchInteraction()
        } else if let field = items.lazy.compactMap({ searchField(in: $0.view) }).first {
            window.makeFirstResponder(field)
        } else {
            log.error("The window has no search field in its toolbar.")
        }
    }

    static func end(in window: NSWindow?) {
        guard let window else { return }
        if TextFocus.isEditing(window) { window.makeFirstResponder(nil) }
        guard let item = window.toolbar?.items.lazy.compactMap({ $0 as? NSSearchToolbarItem }).first else { return }
        item.searchField.stringValue = ""
        item.endSearchInteraction()
    }

    private static func searchField(in view: NSView?) -> NSSearchField? {
        guard let view else { return nil }
        return view as? NSSearchField ?? view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }
}

@MainActor
final class FindModel: ObservableObject {
    struct Row: Identifiable {
        let path: String
        let name: AttributedString
        let folder: String

        var id: String { path }
    }

    static let rowLimit = 100

    let viewer: ViewerModel
    weak var window: NSWindow? {
        didSet { window?.toolbar?.items.forEach(FindFocus.collapse) }
    }
    @Published var text = "" {
        didSet { list() }
    }
    @Published private(set) var rows: [Row] = []
    private(set) var building: Task<Void, Never>?
    private(set) var indexBuilds = 0
    private(set) var focuses = 0
    private var index = FindMatch.Index(names: [])
    private var indexed: [URL] = []
    private var following: AnyCancellable?
    private var adding: AnyCancellable?

    init(viewer: ViewerModel) {
        self.viewer = viewer
        following = viewer.$files.removeDuplicates().sink { [weak self] in self?.build($0) }
        adding = NotificationCenter.default.publisher(for: NSToolbar.willAddItemNotification).sink { FindFocus.collapse($0.userInfo?["item"] as? NSToolbarItem) }
    }

    func perform(_ action: Action, repeated: Bool) -> Bool? {
        guard action == .find else { return nil }
        if !repeated { focus() }
        return true
    }

    func focus() {
        focuses += 1
        FindFocus.begin(in: window)
    }

    func searching(_ on: Bool) {
        viewer.setSearching(on)
        guard !on else { return }
        text = ""
        FindFocus.end(in: window)
    }

    func submit() {
        let files = viewer.files
        let current = indexed == files ? index : FindMatch.Index(names: files.map(\.lastPathComponent))
        guard let target = files.firstIndex(where: { relativePath($0) == text }) ?? FindMatch.matches(text, in: current).first else { return }
        let move: @MainActor () -> Void = { [viewer] in viewer.go(to: target, forward: target >= viewer.index) }
        if !viewer.isCropping || target == viewer.index || !viewer.asksToLeave(move) { move() }
        searching(false)
    }

    private func build(_ files: [URL]) {
        building?.cancel()
        indexBuilds += 1
        building = Task { [weak self] in
            let built = await FindMatch.index(files)
            guard !Task.isCancelled, let self else { return }
            index = built
            indexed = files
            list()
        }
    }

    private func list() {
        rows = FindMatch.matches(text, in: index).prefix(Self.rowLimit).map { position in
            let url = indexed[position]
            let name = url.lastPathComponent
            let path = relativePath(url)
            return Row(path: path, name: FindMatch.highlighted(name, text), folder: String(path.dropLast(name.count + 1)))
        }
    }

    private func relativePath(_ url: URL) -> String {
        guard let root = viewer.folder?.path, url.path.hasPrefix(root + "/") else { return url.lastPathComponent }
        return String(url.path.dropFirst(root.count + 1))
    }
}
