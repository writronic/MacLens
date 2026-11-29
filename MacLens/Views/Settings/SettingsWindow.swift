import AppKit
import Combine
import MacLensInterface
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general, viewer, video, navigation, mouseTrackpad, interface, window, gallery, slideshow, keyboardShortcuts, defaultViewer

    static let option = Option<SettingsPane>("settingsPane", .general)

    var id: Self { self }

    var title: String {
        switch self {
        case .general: String(localized: "General", table: "Settings")
        case .viewer: String(localized: "Viewer", table: "Settings")
        case .video: String(localized: "Video", table: "VideoEngine")
        case .navigation: String(localized: "Navigation", table: "Settings")
        case .mouseTrackpad: String(localized: "Mouse & Trackpad", table: "Settings")
        case .interface: String(localized: "Interface", table: "Settings")
        case .window: String(localized: "Window", table: "Settings")
        case .gallery: String(localized: "Gallery", table: "Settings")
        case .slideshow: String(localized: "Slideshow", table: "Settings")
        case .keyboardShortcuts: String(localized: "Keyboard Shortcuts", table: "Settings")
        case .defaultViewer: String(localized: "Default Viewer", table: "Settings")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .viewer: "photo"
        case .video: "play.rectangle"
        case .navigation: "arrow.left.arrow.right"
        case .mouseTrackpad: "computermouse"
        case .interface: "macwindow"
        case .window: "macwindow.on.rectangle"
        case .gallery: "square.grid.2x2"
        case .slideshow: "play.rectangle.on.rectangle"
        case .keyboardShortcuts: "keyboard"
        case .defaultViewer: "arrow.up.forward.app"
        }
    }
}

struct PaneHistory<Pane: Equatable> {
    private var visited: [Pane]
    private var index = 0

    init(_ first: Pane) { visited = [first] }

    var current: Pane { visited[index] }
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index < visited.count - 1 }

    mutating func visit(_ pane: Pane) {
        guard pane != current else { return }
        visited.removeSubrange((index + 1)...)
        visited.append(pane)
        index += 1
    }

    mutating func back() {
        if canGoBack { index -= 1 }
    }

    mutating func forward() {
        if canGoForward { index += 1 }
    }
}

final class SettingsSelection: ObservableObject {
    @Published private(set) var history: PaneHistory<SettingsPane>
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        history = PaneHistory(SettingsPane.option.read(defaults))
    }

    var pane: SettingsPane { history.current }

    func visit(_ pane: SettingsPane) { change { $0.visit(pane) } }
    func back() { change { $0.back() } }
    func forward() { change { $0.forward() } }

    private func change(_ edit: (inout PaneHistory<SettingsPane>) -> Void) {
        edit(&history)
        defaults.set(pane.rawValue, forKey: SettingsPane.option.key)
    }
}

enum SettingsStep {
    case back, forward

    init?(_ event: NSEvent) {
        switch event.type {
        case .keyDown where event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command:
            switch event.charactersIgnoringModifiers {
            case "[": self = .back
            case "]": self = .forward
            default: return nil
            }
        case .otherMouseDown:
            switch event.buttonNumber {
            case 3: self = .back
            case 4: self = .forward
            default: return nil
            }
        default: return nil
        }
    }
}

final class EscapeClosingWindow: NSWindow {
    var clearsFirst: () -> Bool = { false }

    override func keyDown(with event: NSEvent) {
        event.keyCode == 53 ? cancelOperation(nil) : super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if !clearsFirst() { performClose(sender) }
    }
}

private extension NSToolbarItem.Identifier {
    static let tracking = NSToolbarItem.Identifier("settings-sidebar-tracking")
    static let navigation = NSToolbarItem.Identifier("settings-navigation")
    static let back = NSToolbarItem.Identifier("settings-back")
    static let forward = NSToolbarItem.Identifier("settings-forward")
}

final class SettingsWindow: NSWindowController, NSToolbarDelegate, NSToolbarItemValidation, NSWindowDelegate {
    enum Metrics {
        static let size = NSSize(width: 978, height: 604)
        static let minSize = NSSize(width: 850, height: 525)
        static let sidebarWidth: CGFloat = 240
        static let sliderTrack: CGFloat = 240
        static let sliderValue: CGFloat = 48
        static let sliderGap: CGFloat = 8
        static let searchFieldWidth: CGFloat = 220
        static let searchFieldHeight: CGFloat = 24
        static let searchInset: CGFloat = 10
        static let searchGap: CGFloat = 8
        static let resultHeaderIndent: CGFloat = 18
        static let resultHeaderTop: CGFloat = 10
        static let resultHeaderBottom: CGFloat = 4
        static let resultRadius: CGFloat = 8
        static let resultPadding: CGFloat = 8
        static let flashHold = Duration.milliseconds(1200)
        static let flashFade = 0.3
        static let flashStroke: CGFloat = 2
        static let flashWashLight = 0.10
        static let flashWashDark = 0.12
    }

    static let frameName = "settings"

    let selection: SettingsSelection
    let defaultViewer: DefaultViewerModel
    let videoEngine: VideoEngineRowModel
    let shortcuts: ShortcutsEditor
    let search: SettingsSearchModel
    private let textUndo = UndoManager()
    private let defaults: UserDefaults
    private let launched: AppLanguage
    private let reopen: @MainActor () throws -> Void
    private let updates: UpdatesModel
    private var monitor: Any?
    private var titling: AnyCancellable?
    private let split = NSSplitViewController()
    private lazy var navigation: NSToolbarItemGroup = {
        let group = NSToolbarItemGroup(itemIdentifier: .navigation)
        group.subitems = [
            item(.back, String(localized: "Back", table: "Settings"), "chevron.left", #selector(goBack)),
            item(.forward, String(localized: "Forward", table: "Settings"), "chevron.right", #selector(goForward)),
        ]
        group.controlRepresentation = .expanded
        group.selectionMode = .momentary
        group.isNavigational = true
        return group
    }()

    init(
        defaults: UserDefaults = .standard,
        system: DefaultViewerSystem = .empty,
        engine: any VideoEngineStoring = PreviewVideoEngine(),
        keymaps: StoredKeymap = .shared,
        updates: UpdatesModel = .idle,
        reopen: @escaping @MainActor () throws -> Void = { try Relaunch.relaunch() }
    ) {
        self.defaults = defaults
        self.reopen = reopen
        self.updates = updates
        launched = AppLanguage.option.read(defaults)
        selection = SettingsSelection(defaults: defaults)
        defaultViewer = DefaultViewerModel(system: system, defaults: defaults)
        videoEngine = VideoEngineRowModel(store: engine, defaults: defaults)
        shortcuts = ShortcutsEditor(keymaps: keymaps, defaults: defaults)
        search = SettingsSearchModel(settings: selection)
        super.init(window: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        if window == nil { build() }
        installMonitor()
        showWindow(nil)
    }

    func show(pane: SettingsPane) {
        selection.visit(pane)
        show()
    }

    func showShortcuts(filter: String) {
        shortcuts.filter = filter
        show(pane: .keyboardShortcuts)
    }

    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window, !shortcuts.isRecording else { return event }
        if isPlainEscape(event), !search.query.isEmpty, !composing(in: window),
           searchFocused(in: window) || selection.pane != .keyboardShortcuts || shortcuts.escape == .closeWindow {
            _ = search.escape()
            return nil
        }
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
            return focusSearch(in: window) ? nil : event
        }
        if selection.pane == .keyboardShortcuts, !composing(in: window), handleShortcutKey(event, in: window) { return nil }
        guard let step = SettingsStep(event) else { return event }
        switch step {
        case .back: selection.back()
        case .forward: selection.forward()
        }
        return nil
    }

    private func isPlainEscape(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.keyCode == 53 && event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
    }

    private func searchFocused(in window: NSWindow) -> Bool {
        guard let field = search.field else { return false }
        return (window.firstResponder as? NSText)?.delegate === field
    }

    private func composing(in window: NSWindow) -> Bool {
        (window.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    private func focusSearch(in window: NSWindow) -> Bool {
        guard let field = search.field, window.makeFirstResponder(field) else { return false }
        field.selectText(nil)
        return true
    }

    private func handleShortcutKey(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        switch event.keyCode {
        case 53:
            switch shortcuts.escape {
            case .clearFilter: shortcuts.filter = ""
            case .closeWindow: window.performClose(nil)
            case .stopRecording: return false
            }
            return true
        case 36, 76:
            guard let cell = shortcuts.focused else { return false }
            shortcuts.record(cell)
            return true
        default:
            return false
        }
    }

    func windowWillClose(_ notification: Notification) { search.clear() }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        window.firstResponder is NSText ? textUndo : shortcuts.undoManager
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.tracking, .navigation] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.tracking, .navigation] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .tracking: NSTrackingSeparatorToolbarItem(identifier: itemIdentifier, splitView: split.splitView, dividerIndex: 0)
        case .navigation: navigation
        default: nil
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case .back: selection.history.canGoBack
        case .forward: selection.history.canGoForward
        default: true
        }
    }

    @objc func goBack(_ sender: Any?) { selection.back() }

    @objc func goForward(_ sender: Any?) { selection.forward() }

    private func item(_ identifier: NSToolbarItem.Identifier, _ label: String, _ symbol: String, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.isNavigational = true
        item.target = self
        item.action = action
        return item
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func build() {
        let window = EscapeClosingWindow(
            contentRect: NSRect(origin: .zero, size: Metrics.size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.identifier = NSUserInterfaceItemIdentifier(Self.frameName)
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: "settings-toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        let sidebar = NSHostingController(rootView: SettingsSidebar(selection: selection, search: search))
        sidebar.sizingOptions = []
        let detail = NSHostingController(rootView: SettingsDetail(selection: selection, defaults: defaults, launched: launched, defaultViewer: defaultViewer, videoEngine: videoEngine, shortcuts: shortcuts, updates: updates, reopen: reopen).environment(\.settingsSearch, search))
        detail.sizingOptions = []
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = Metrics.sidebarWidth
        sidebarItem.maximumThickness = Metrics.sidebarWidth
        sidebarItem.allowsFullHeightLayout = true
        split.splitViewItems = [sidebarItem, NSSplitViewItem(viewController: detail)]
        window.contentViewController = split
        window.setContentSize(Metrics.size)
        window.minSize = Metrics.minSize
        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        self.window = window

        titling = selection.$history.sink { [weak self, weak window] history in
            window?.title = history.current.title
            self?.navigation.subitems.first { $0.itemIdentifier == .back }?.isEnabled = history.canGoBack
            self?.navigation.subitems.first { $0.itemIdentifier == .forward }?.isEnabled = history.canGoForward
        }
    }
}

private struct SettingsSidebar: View {
    @ObservedObject var selection: SettingsSelection
    @ObservedObject var search: SettingsSearchModel

    var body: some View {
        Group {
            if search.isSearching {
                SettingsSearchResults(model: search)
            } else {
                List(SettingsPane.allCases, selection: Binding<SettingsPane?>(get: { selection.pane }, set: { if let pane = $0 { selection.visit(pane) } })) { pane in
                    Label(pane.title, systemImage: pane.symbol).tag(pane)
                }
                .listStyle(.sidebar)
            }
        }
        .safeAreaInset(edge: .top, spacing: SettingsWindow.Metrics.searchGap) {
            SettingsSearchField(model: search)
                .frame(width: SettingsWindow.Metrics.searchFieldWidth, height: SettingsWindow.Metrics.searchFieldHeight)
                .padding(.horizontal, SettingsWindow.Metrics.searchInset)
        }
    }
}

private struct SettingsDetail: View {
    @ObservedObject var selection: SettingsSelection
    let defaults: UserDefaults
    let launched: AppLanguage
    let defaultViewer: DefaultViewerModel
    let videoEngine: VideoEngineRowModel
    let shortcuts: ShortcutsEditor
    let updates: UpdatesModel
    let reopen: @MainActor () throws -> Void

    var body: some View {
        switch selection.pane {
        case .general: GeneralPane(defaults: defaults, launched: launched, reopen: reopen, updates: updates)
        case .viewer: ViewerPane(defaults: defaults)
        case .video: VideoPane(model: videoEngine, reopen: reopen)
        case .navigation: NavigationPane(defaults: defaults, editor: shortcuts)
        case .mouseTrackpad: MouseTrackpadPane(defaults: defaults)
        case .interface: InterfacePane(defaults: defaults)
        case .window: WindowPane(defaults: defaults)
        case .gallery: GalleryPane(defaults: defaults)
        case .slideshow: SlideshowPane(defaults: defaults)
        case .keyboardShortcuts: ShortcutsPane(editor: shortcuts)
        case .defaultViewer: DefaultViewerPane(model: defaultViewer)
        }
    }
}
