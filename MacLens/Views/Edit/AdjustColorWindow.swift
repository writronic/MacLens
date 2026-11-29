import AppKit
import Combine
import Foundation
import SwiftUI

struct AdjustColorFocus {
    let edit: EditModel
    let zoom: ZoomModel?
    let actions: FileActionsModel?
    let gallery: GalleryModel?
    let find: FindModel?
}

final class AdjustColorHost: NSHostingView<AdjustColorRoot> {
    override var needsPanelToBecomeKey: Bool { false }
}

@MainActor
final class AdjustColorWindow: NSObject, NSWindowDelegate {
    static let shared = AdjustColorWindow(autosaveName: "Adjust Color", defaults: .standard)

    let model = AdjustColorModel()
    let panel: NSPanel
    let host: AdjustColorHost
    private let defaults: UserDefaults
    private let frameKey: String
    private var viewerClosing: AnyCancellable?
    private var isOpen = false

    init(autosaveName: String, defaults: UserDefaults) {
        self.defaults = defaults
        frameKey = "NSWindow Frame \(autosaveName)"
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 640), styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered, defer: true
        )
        host = AdjustColorHost(rootView: AdjustColorRoot(model: model, focus: nil))
        super.init()
        panel.tabbingMode = .disallowed
        panel.title = String(localized: "Adjust Color", table: "Edit")
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.contentView = host
        if let saved = defaults.string(forKey: frameKey) { panel.setFrame(from: saved) } else { panel.center() }
        panel.delegate = self
    }

    func show(_ focus: AdjustColorFocus) {
        isOpen = true
        if model.edit === focus.edit { host.rootView = AdjustColorRoot(model: model, focus: focus) } else { bind(focus) }
        if let viewer = focus.edit.window, !panel.isVisible, defaults.string(forKey: frameKey) == nil { place(beside: viewer) }
        panel.orderFrontRegardless()
    }

    func retarget(_ focus: AdjustColorFocus) {
        if isOpen, model.edit !== focus.edit { bind(focus) }
    }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
    }

    func windowDidMove(_ notification: Notification) {
        defaults.set(panel.frameDescriptor, forKey: frameKey)
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        model.edit?.undoManager()
    }

    private func bind(_ focus: AdjustColorFocus?) {
        host.rootView = AdjustColorRoot(model: model, focus: focus)
        model.follow(focus?.edit)
        viewerClosing = focus?.edit.window.map { viewer in
            NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: viewer).sink { [weak self] _ in self?.bind(nil) }
        }
    }

    private func place(beside viewer: NSWindow) {
        guard let screen = viewer.screen?.visibleFrame else { return }
        panel.setFrameOrigin(Self.origin(beside: viewer.frame, size: panel.frame.size, screen: screen))
    }

    static func origin(beside viewer: NSRect, size: NSSize, screen: NSRect) -> NSPoint {
        NSPoint(x: min(viewer.maxX + 20, screen.maxX - size.width), y: max(viewer.maxY - 40 - size.height, screen.minY))
    }
}

struct AdjustColorItem: View {
    let focus: AdjustColorFocus?
    private let enabled: Bool

    init(edit: EditModel?, viewer: ViewerModel?, focus: AdjustColorFocus?) {
        self.focus = focus
        enabled = viewer != nil && edit?.canEditPicture == true
    }

    var body: some View {
        Button { if let focus { AdjustColorWindow.shared.show(focus) } } label: { Text("Adjust Color…", tableName: "Edit") }
            .shortcut(.adjustColor)
            .disabled(!enabled)
    }
}
