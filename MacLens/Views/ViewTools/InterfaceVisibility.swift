import AppKit
import Combine
import Foundation

final class InterfaceVisibility: NSObject {
    struct Snapshot: Equatable {
        var titlebarAppearsTransparent: Bool
        var fullSizeContent: Bool
        var buttons: [NSWindow.ButtonType: Bool]?

        init(_ window: NSWindow) {
            titlebarAppearsTransparent = window.titlebarAppearsTransparent
            fullSizeContent = window.styleMask.contains(.fullSizeContentView)
        }

        func restore(_ window: NSWindow) {
            window.titlebarAppearsTransparent = titlebarAppearsTransparent
            if fullSizeContent { window.styleMask.insert(.fullSizeContentView) } else { window.styleMask.remove(.fullSizeContentView) }
            restoreButtons(window)
        }

        func restoreButtons(_ window: NSWindow) {
            for (type, hidden) in buttons ?? [:] { window.standardWindowButton(type)?.isHidden = hidden }
        }
    }

    static let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    static func toolbarShows(showsToolbar: Bool, interfaceHidden: Bool) -> Bool { showsToolbar && !interfaceHidden }

    static func titleVisibility(showsToolbar: Bool, interfaceHidden: Bool) -> NSWindow.TitleVisibility {
        interfaceHidden || showsToolbar ? .hidden : .visible
    }

    private(set) weak var window: NSWindow?
    private weak var boundToolbar: NSToolbar?
    private let isFullScreen: () -> Bool
    private let toolbarMoved: (Bool) -> Void
    private let showMoved: (ToolbarShow) -> Void
    private var fullScreenMoved: (Bool) -> Void
    private var showsToolbar = ViewToolsOptions.showsToolbar.fallback
    private var interfaceHidden = ViewToolsOptions.interfaceHidden.fallback
    private var show = ViewToolsOptions.toolbarShow.fallback
    private var saved: Snapshot?
    private var inFullScreen = false
    private var applied: Bool?
    private var applying = false
    private var toolbarWatch: AnyCancellable?
    private var modeWatch: AnyCancellable?
    private var windowWatch: AnyCancellable?
    private var titleWatch: AnyCancellable?

    init(
        window: NSWindow, isFullScreen: (() -> Bool)? = nil, center: NotificationCenter = .default, toolbarMoved: @escaping (Bool) -> Void,
        showMoved: @escaping (ToolbarShow) -> Void = { _ in }, fullScreenMoved: @escaping (Bool) -> Void = { _ in }
    ) {
        self.window = window
        self.isFullScreen = isFullScreen ?? { [weak window] in window?.styleMask.contains(.fullScreen) ?? false }
        self.toolbarMoved = toolbarMoved
        self.showMoved = showMoved
        self.fullScreenMoved = fullScreenMoved
        super.init()
        center.addObserver(self, selector: #selector(willEnterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
        center.addObserver(self, selector: #selector(didExitFullScreen), name: NSWindow.didExitFullScreenNotification, object: window)
        center.addObserver(self, selector: #selector(willClose), name: NSWindow.willCloseNotification, object: window)
        windowWatch = window.publisher(for: \.toolbar, options: [.new]).sink { [weak self] _ in
            self?.bindToolbar()
            self?.applyToolbar()
            self?.applyMode()
        }
        titleWatch = window.publisher(for: \.titleVisibility, options: [.new]).sink { [weak self] _ in self?.applyTitle() }
    }

    func update(show: ToolbarShow) {
        self.show = show
        bindToolbar()
        applyMode()
    }

    func update(showsToolbar: Bool, interfaceHidden: Bool) {
        var showsToolbar = showsToolbar
        if let toolbar = window?.toolbar, let applied, toolbar.isVisible != applied {
            showsToolbar = toolbar.isVisible
            toolbarMoved(showsToolbar)
        }
        self.showsToolbar = showsToolbar
        self.interfaceHidden = interfaceHidden
        bindToolbar()
        applyWindow()
        applyToolbar()
        applyTitle()
    }

    private var fullScreen: Bool { inFullScreen || isFullScreen() }

    private func applyWindow() {
        guard let window else { return }
        if interfaceHidden { hide(window) } else { show(window) }
    }

    private func hide(_ window: NSWindow) {
        var snapshot = saved ?? Snapshot(window)
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        if !fullScreen {
            snapshot.buttons = snapshot.buttons ?? Dictionary(uniqueKeysWithValues: Self.buttonTypes.map { ($0, window.standardWindowButton($0)?.isHidden ?? false) })
            for type in Self.buttonTypes { window.standardWindowButton(type)?.isHidden = true }
        }
        saved = snapshot
    }

    private func show(_ window: NSWindow) {
        saved?.restore(window)
        saved = nil
    }

    private func bindToolbar() {
        guard let toolbar = window?.toolbar, toolbar !== boundToolbar else { return }
        boundToolbar = toolbar
        Availability.locksDisplayMode(toolbar)
        toolbarWatch = toolbar.publisher(for: \.isVisible, options: [.new]).sink { [weak self] in self?.toolbarVisibilityChanged($0) }
        modeWatch = toolbar.publisher(for: \.displayMode, options: [.new]).sink { [weak self] in self?.displayModeChanged($0) }
    }

    private func applyToolbar() {
        guard let toolbar = window?.toolbar else { return }
        let shows = Self.toolbarShows(showsToolbar: showsToolbar, interfaceHidden: interfaceHidden)
        applied = shows
        guard toolbar.isVisible != shows else { return }
        applying = true
        toolbar.isVisible = shows
        applying = false
    }

    private func applyTitle() {
        guard let window else { return }
        let wanted = Self.titleVisibility(showsToolbar: showsToolbar, interfaceHidden: interfaceHidden)
        if window.titleVisibility != wanted { window.titleVisibility = wanted }
    }

    private func applyMode() {
        guard let toolbar = window?.toolbar, toolbar.displayMode != show.displayMode else { return }
        applying = true
        toolbar.displayMode = show.displayMode
        applying = false
    }

    private func displayModeChanged(_ mode: NSToolbar.DisplayMode) {
        guard !applying, mode != show.displayMode else { return }
        if let moved = ToolbarShow(mode) {
            show = moved
            showMoved(moved)
        }
        applyMode()
    }

    private func toolbarVisibilityChanged(_ visible: Bool) {
        guard !applying, visible != applied else { return }
        showsToolbar = visible
        toolbarMoved(visible)
        applyToolbar()
        applyTitle()
    }

    @objc private func willEnterFullScreen(_ notification: Notification) {
        inFullScreen = true
        fullScreenMoved(true)
        guard let window, var snapshot = saved else { return }
        snapshot.restoreButtons(window)
        snapshot.buttons = nil
        saved = snapshot
    }

    @objc private func didExitFullScreen(_ notification: Notification) {
        inFullScreen = false
        fullScreenMoved(false)
        applyWindow()
        applyTitle()
    }

    @objc private func willClose(_ notification: Notification) {
        window = nil
        fullScreenMoved = { _ in }
        toolbarWatch = nil
        modeWatch = nil
        windowWatch = nil
        titleWatch = nil
    }
}

extension ToolbarShow {
    var displayMode: NSToolbar.DisplayMode { self == .iconAndText ? .iconAndLabel : .iconOnly }

    init?(_ mode: NSToolbar.DisplayMode) {
        switch mode {
        case .iconAndLabel: self = .iconAndText
        case .iconOnly: self = .iconOnly
        case .labelOnly: self = .textOnly
        default: return nil
        }
    }
}
