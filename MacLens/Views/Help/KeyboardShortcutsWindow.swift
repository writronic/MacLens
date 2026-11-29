import AppKit
import Combine
import SwiftUI

private extension NSToolbarItem.Identifier {
    static let edit = NSToolbarItem.Identifier("keyboard-shortcuts-edit")
    static let search = NSToolbarItem.Identifier("keyboard-shortcuts-search")
}

final class KeyboardShortcutsSearch: ObservableObject {
    @Published var text = ""
}

final class KeyboardShortcutsWindow: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate, NSWindowDelegate {
    enum Metrics {
        static let size = NSSize(width: 480, height: 640)
        static let minSize = NSSize(width: 400, height: 320)
        static let searchWidth: CGFloat = 140
    }

    static let windowID = "keyboard-shortcuts"
    static let tableID = "keyboard-shortcuts-table"

    static func rowID(_ action: Action) -> String { "keyboard-shortcuts-row-\(action.rawValue)" }

    static func groups(_ query: String, in keymap: Keymap) -> [ShortcutsEditor.Group] {
        ShortcutsEditor.groups(of: Action.allCases.filter { $0.isAvailable && ShortcutsEditor.matches($0, query, in: keymap) })
    }

    private let visibleFrame: @MainActor (NSWindow) -> NSRect?
    private let frameName: String
    private let edit: (String) -> Void
    private let query: KeyboardShortcutsSearch
    private let editItem = NSToolbarItem(itemIdentifier: .edit)
    private let searchItem = NSSearchToolbarItem(itemIdentifier: .search)
    private var placed = false

    init(
        keymaps: StoredKeymap = .shared,
        visibleFrame: @escaping @MainActor (NSWindow) -> NSRect? = { ($0.screen ?? NSScreen.main)?.visibleFrame },
        frameName: String = KeyboardShortcutsWindow.windowID,
        edit: @escaping (String) -> Void
    ) {
        self.visibleFrame = visibleFrame
        self.frameName = frameName
        self.edit = edit
        let query = KeyboardShortcutsSearch()
        self.query = query
        let host = NSHostingController(
            rootView: KeyboardShortcutsView(keymaps: keymaps, query: query).frame(minWidth: Metrics.minSize.width, minHeight: Metrics.minSize.height)
        )
        host.sizingOptions = [.minSize]
        let window = EscapeClosingWindow(
            contentRect: NSRect(origin: .zero, size: Metrics.size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.contentViewController = host
        window.setContentSize(Metrics.size)
        window.title = String(localized: "Keyboard Shortcuts", table: "Settings")
        window.identifier = NSUserInterfaceItemIdentifier(Self.windowID)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.toolbarStyle = .expanded
        super.init(window: window)
        window.delegate = self
        window.clearsFirst = { [weak self] in self?.clearsSearch() ?? false }
        editItem.title = String(localized: "Edit Shortcuts…", table: "Settings")
        editItem.label = editItem.title
        editItem.isBordered = true
        editItem.target = self
        editItem.action = #selector(editShortcuts(_:))
        let placeholder = String(localized: "Search", table: "Settings")
        searchItem.label = placeholder
        searchItem.searchField.placeholderString = placeholder
        searchItem.preferredWidthForSearchField = Metrics.searchWidth
        searchItem.searchField.sendsSearchStringImmediately = true
        searchItem.searchField.delegate = self
        searchItem.searchField.target = self
        searchItem.searchField.action = #selector(searchChanged(_:))
        let toolbar = NSToolbar(identifier: "keyboard-shortcuts-toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        Availability.locksDisplayMode(toolbar)
        window.toolbar = toolbar
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        if !placed, let window {
            placed = true
            place(window)
        }
        showWindow(nil)
    }

    private func place(_ window: NSWindow) {
        window.layoutIfNeeded()
        let chrome = window.frame.height - window.contentLayoutRect.height
        if !window.setFrameUsingName(frameName) {
            let scale = window.backingScaleFactor
            var height = Metrics.size.height + chrome
            if let visible = visibleFrame(window) { height = min(height, visible.height) }
            height = (height * scale).rounded(.down) / scale
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: Metrics.size.width, height: height)), display: false)
            window.center()
            let origin = window.frame.origin
            window.setFrameOrigin(NSPoint(x: (origin.x * scale).rounded() / scale, y: (origin.y * scale).rounded() / scale))
        }
        _ = window.setFrameAutosaveName(frameName)
    }

    private func clearsSearch() -> Bool {
        guard !query.text.isEmpty else { return false }
        query.text = ""
        searchItem.searchField.stringValue = ""
        return true
    }

    @objc private func editShortcuts(_ sender: Any?) { edit(query.text) }

    @objc private func searchChanged(_ sender: NSSearchField) { query.text = sender.stringValue }

    func windowWillClose(_ notification: Notification) { _ = clearsSearch() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)), !textView.hasMarkedText() else { return false }
        window?.cancelOperation(nil)
        return true
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, .edit, .search] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, .edit, .search] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .edit: editItem
        case .search: searchItem
        default: nil
        }
    }
}

struct KeyboardShortcutsView: View {
    @ObservedObject var keymaps: StoredKeymap
    @ObservedObject var query: KeyboardShortcutsSearch

    var body: some View {
        content(KeyboardShortcutsWindow.groups(query.text, in: keymaps.keymap))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(KeyboardShortcutsWindow.tableID)
    }

    @ViewBuilder private func content(_ groups: [ShortcutsEditor.Group]) -> some View {
        if groups.isEmpty {
            Text("No Results", tableName: "Settings")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Form {
                ForEach(groups, id: \.group) { group in
                    Section {
                        ForEach(group.actions, id: \.rawValue) { row($0) }
                    } header: {
                        Text(verbatim: group.group.title)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private func row(_ action: Action) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: action.title).layoutPriority(1)
            keys(keymaps.keymap[action]).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(KeyboardShortcutsWindow.rowID(action))
    }

    @ViewBuilder private func keys(_ triggers: [Trigger]) -> some View {
        if triggers.isEmpty {
            Text("None", tableName: "Settings").foregroundStyle(.tertiary)
        } else {
            TagFlowLayout(spacing: 4, stretchesLast: false, trailing: true) {
                ForEach(triggers.indices, id: \.self) { cap(triggers[$0]) }
            }
        }
    }

    private func cap(_ trigger: Trigger) -> some View {
        let shape = RoundedRectangle(cornerRadius: Availability.keyCapRadius)
        return Text(verbatim: trigger.label)
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(minWidth: 22)
            .background(shape.fill(Color(nsColor: .quinaryLabelColor)))
            .overlay(shape.strokeBorder(Color(nsColor: .quaternaryLabelColor)))
            .accessibilityLabel(Text(verbatim: trigger.spoken))
    }
}
