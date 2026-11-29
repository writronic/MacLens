import AppKit
import Combine
import MacLensInterface
import SwiftUI

final class ViewerUndoPanel: NSPanel {
    weak var model: InspectorModel?

    override var undoManager: UndoManager? { model?.followedWindow?.undoManager ?? super.undoManager }
}

@MainActor
final class InspectorPanel: NSObject, ObservableObject, NSWindowDelegate {
    static let appAutosaveName = "Inspector"
    static let shared = InspectorPanel(autosaveName: appAutosaveName, defaults: .standard)

    let model: InspectorModel
    let panel: ViewerUndoPanel
    @Published private(set) var shown: Bool
    private let defaults: UserDefaults
    private let frameKey: String
    private var restored = false
    private var tracking: AnyCancellable?
    private var waiting: AnyCancellable?
    private var content: (@MainActor (InspectorModel) -> NSView)?

    init(
        autosaveName: String, defaults: UserDefaults, model: InspectorModel = InspectorModel(), menus: NotificationCenter = .default,
        content: @escaping @MainActor (InspectorModel) -> NSView = { NSHostingView(rootView: InspectorView(model: $0)) }
    ) {
        self.content = content
        self.model = model
        self.defaults = defaults
        frameKey = "NSWindow Frame \(autosaveName)"
        shown = InspectorOptions.shown.read(defaults)
        panel = ViewerUndoPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 640), styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered, defer: true
        )
        super.init()
        model.shown = shown
        tracking = menus.publisher(for: NSMenu.didBeginTrackingNotification).sink { [weak self] _ in self?.model.refresh() }
        panel.model = model
        model.undoManager = { [weak self] in self?.panel.undoManager }
        panel.tabbingMode = .disallowed
        panel.collectionBehavior.insert(.fullScreenAuxiliary)
        panel.title = String(localized: "Inspector", table: "Inspector")
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        if let saved = defaults.string(forKey: frameKey) { panel.setFrame(from: saved) } else { panel.center() }
        panel.delegate = self
    }

    var toggleTitle: String {
        shown ? String(localized: "Hide Inspector", table: "Inspector") : String(localized: "Show Inspector", table: "Inspector")
    }

    func follow(_ viewer: ViewerModel, editor: any MetadataEditing) {
        model.use(editor)
        model.follow(viewer)
        guard !restored || waiting != nil else { return }
        restored = true
        guard shown else { return }
        if viewer.content.endsAnOpen { return show() }
        waiting = viewer.$content.first { $0.endsAnOpen }.sink { [weak self] _ in
            guard let self, shown else { return }
            show()
        }
    }

    func toggle() {
        if shown { hide() } else { show() }
    }

    func show() {
        waiting = nil
        if let content {
            self.content = nil
            let frame = panel.frame
            panel.contentView = content(model)
            panel.setFrame(frame, display: false)
        }
        remember(true)
        panel.orderFrontRegardless()
    }

    func hide() {
        waiting = nil
        remember(false)
        _ = panel.makeFirstResponder(nil)
        panel.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) {
        remember(false)
        _ = panel.makeFirstResponder(nil)
    }

    func windowDidResignKey(_ notification: Notification) { _ = panel.makeFirstResponder(nil) }

    func windowDidMove(_ notification: Notification) { rememberFrame() }

    func windowDidResize(_ notification: Notification) { rememberFrame() }

    private func remember(_ shown: Bool) {
        self.shown = shown
        model.shown = shown
        defaults.set(shown, forKey: InspectorOptions.shown.key)
    }

    private func rememberFrame() { defaults.set(panel.frameDescriptor, forKey: frameKey) }
}
