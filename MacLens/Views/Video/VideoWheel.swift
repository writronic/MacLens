import AVKit
import AppKit
import SwiftUI

struct VideoWheel<Content: View>: NSViewRepresentable {
    let keymap: Keymap
    let scrolling: KeymapOptions.Scrolling
    let content: Content
    let bar: VideoBarModel?
    let contextMenu: () -> NSMenu?
    let step: (Int) -> Void
    let perform: (Action, TimeInterval) -> Void

    func makeNSView(context: Context) -> VideoWheelView<Content> {
        let view = VideoWheelView(rootView: content)
        view.sizingOptions = []
        return view
    }

    func updateNSView(_ view: VideoWheelView<Content>, context: Context) {
        view.rootView = content
        view.keymap = keymap
        view.scrolling = scrolling
        view.bar = bar
        view.contextMenu = contextMenu
        view.step = step
        view.perform = perform
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: VideoWheelView<Content>, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

final class VideoWheelView<Content: View>: NSHostingView<Content> {
    var keymap = Keymap()
    var scrolling = KeymapOptions.Scrolling.automatic
    var step: (Int) -> Void = { _ in }
    var perform: (Action, TimeInterval) -> Void = { _, _ in }
    weak var bar: VideoBarModel?
    var contextMenu: () -> NSMenu? = { nil }
    var popUp: (NSMenu, NSEvent, NSView) -> Void = { NSMenu.popUpContextMenu($0, with: $1, for: $2) }
    let pointer = PointerNavigation()
    private var notches = WheelNotches()
    private var monitor: Any?
    private var firstPressOnVideo = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown, self.togglesFullScreen(event) { return nil }
            return self.opensMenu(event) ? nil : event
        }
    }

    private func overBar(_ event: NSEvent) -> Bool {
        guard let bar, bar.shows else { return false }
        return bar.frame.contains(convert(event.locationInWindow, from: nil))
    }

    private func opensMenu(_ event: NSEvent) -> Bool {
        guard event.type == .rightMouseDown || event.modifierFlags.contains(.control),
              let window, event.window === window, window.attachedSheet == nil, !overBar(event),
              let hit = window.contentView?.superview?.hitTest(event.locationInWindow), hit.isDescendant(of: self),
              !isPlayerControl(hit), let menu = contextMenu() else { return false }
        popUp(menu, event, self)
        return true
    }

    private func isPlayerControl(_ hit: NSView) -> Bool {
        var view: NSView? = hit
        var control = false
        while let current = view, current !== self {
            if current is AVPlayerView { return control }
            control = control || current is NSControl
            view = current.superview
        }
        return false
    }

    private func togglesFullScreen(_ event: NSEvent) -> Bool {
        if event.clickCount == 1 { firstPressOnVideo = false }
        guard let window, event.window === window else { return false }
        let onVideo = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) && !overBar(event) && isVideo(window.contentView?.superview?.hitTest(event.locationInWindow))
        if event.clickCount == 1 { firstPressOnVideo = onVideo }
        guard event.clickCount == 2, onVideo, firstPressOnVideo else { return false }
        window.toggleFullScreen(nil)
        return true
    }

    private func isVideo(_ hit: NSView?) -> Bool {
        var view = hit
        while let current = view, !(current is NSControl) {
            if current is EngineSurface.Surface || current is AVPlayerView { return true }
            view = current.superview
        }
        return false
    }

    override func scrollWheel(with event: NSEvent) {
        if let action = notch(event) {
            guard notches.takes(event) else { return }
            switch action {
            case .next: step(1)
            case .previous: step(-1)
            default: perform(action, event.timestamp)
            }
            return
        }
        if !pointer.swiped(event, step: { [weak self] in self?.step($0) }) { super.scrollWheel(with: event) }
    }

    private func notch(_ event: NSEvent) -> Action? {
        guard WheelSource.classify(event, scrolling: scrolling) == .mouseWheel,
              event.phase.isEmpty, event.momentumPhase.isEmpty, let trigger = Trigger(event) else { return nil }
        return keymap.action(for: trigger)
    }
}
