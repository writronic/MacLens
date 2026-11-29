import AppKit
import Foundation
import SwiftUI

struct BarMenus: NSViewRepresentable {
    static let space = "barMenus"

    let defaults: UserDefaults
    let customizer: BarCustomizer
    var spots = StatusBar.Spots()

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.defaults = defaults
        view.customizer = customizer
        view.spots = spots
    }

    static var mirrored: Bool { NSApp.userInterfaceLayoutDirection == .rightToLeft }

    static func title(_ move: BarMove, from bar: BarSlot.Bar) -> String {
        switch move {
        case .across: bar == .top ? String(localized: "Move to Status Bar", table: "ViewTools") : String(localized: "Move to Toolbar", table: "ViewTools")
        case .left: String(localized: "Move Left", table: "ViewTools")
        case .right: String(localized: "Move Right", table: "ViewTools")
        case .remove: String(localized: "Remove Item", table: "ViewTools")
        }
    }

    static func title(_ show: ToolbarShow) -> String {
        switch show {
        case .iconAndText: String(localized: "Icon and Text", table: "ViewTools")
        case .iconOnly: String(localized: "Icon Only", table: "ViewTools")
        case .textOnly: String(localized: "Text Only", table: "ViewTools")
        }
    }

    static func moved(_ layout: BarLayout, _ move: BarMove, _ tool: BarTool, at slot: BarSlot? = nil) -> BarLayout? {
        guard let slot = slot ?? layout.slot(of: tool) else { return nil }
        return layout.applying(move, at: slot, mirrored: slot.bar == .top && mirrored)
    }

    static func run(_ move: BarMove, on tool: BarTool, at slot: BarSlot? = nil, in defaults: UserDefaults) {
        guard let layout = moved(ViewToolsOptions.barLayout.read(defaults), move, tool, at: slot) else { return }
        defaults.set(layout.rawValue, forKey: ViewToolsOptions.barLayout.key)
    }

    static func menu(
        tool: BarTool?, layout: BarLayout, show: ToolbarShow, defaults: UserDefaults, in bar: BarSlot.Bar = .top, at slot: BarSlot? = nil, customize: @escaping () -> Void
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.allowsContextMenuPlugIns = false
        if let tool, let slot = slot ?? layout.slot(of: tool) {
            for move in BarMove.allCases {
                let item = GalleryMenuAction.item(title(move, from: slot.bar)) { run(move, on: tool, at: slot, in: defaults) }
                item.isEnabled = moved(layout, move, tool, at: slot) != nil
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        if bar == .top {
            for choice in ToolbarShow.allCases {
                let item = GalleryMenuAction.item(title(choice)) { defaults.set(choice.rawValue, forKey: ViewToolsOptions.toolbarShow.key) }
                item.state = choice == show ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        menu.addItem(GalleryMenuAction.item(String(localized: "Customize Toolbar…", table: "ViewTools"), run: customize))
        if bar == .bottom {
            let hide = GalleryMenuAction.item(String(localized: "Hide Status Bar", table: "ViewTools")) { ViewTools.toggleStatusBar(in: defaults) }
            if let key = StoredKeymap.shared.keymap.menuKey(.toggleStatusBar) {
                let flags: [(EventModifiers, NSEvent.ModifierFlags)] = [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift)]
                hide.keyEquivalent = String(key.key.character)
                hide.keyEquivalentModifierMask = NSEvent.ModifierFlags(flags.filter { key.modifiers.contains($0.0) }.map(\.1))
            }
            menu.addItem(hide)
        }
        return menu
    }

    final class MonitorView: NSView, NSDraggingSource {
        var defaults = UserDefaults.standard
        weak var customizer: BarCustomizer?
        var spots = StatusBar.Spots()
        var popUp: (NSMenu, NSEvent, NSView) -> Void = { NSMenu.popUpContextMenu($0, with: $1, for: $2) }
        var isFullScreen: (NSWindow) -> Bool = { $0.styleMask.contains(.fullScreen) }
        var beginDrag: (NSView, NSDraggingItem, NSEvent, any NSDraggingSource) -> Void = { _ = $0.beginDraggingSession(with: [$1], event: $2, source: $3) }
        var currentEvent: () -> NSEvent? = { NSApp.currentEvent }
        var buttons: () -> Int = { NSEvent.pressedMouseButtons }
        private(set) var dragged: BarTool?
        private var from: BarSlot?
        private var span: CGFloat?
        private var press: NSPoint?
        private var frozen: (top: [CGFloat?], bottom: [CGFloat])?
        private var monitor: Any?

        static let disc: CGFloat = 36
        static let reach: CGFloat = 20

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        private var layout: BarLayout { ViewToolsOptions.barLayout.read(defaults) }

        func handle(_ event: NSEvent) -> NSEvent? {
            let menus = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
            guard menus || event.modifierFlags.contains(.command), let owner = window, let target = event.window,
                  target === owner || (target.parent === owner && isFullScreen(owner)), owner.attachedSheet == nil, !AutoScroll.owns(event) else { return event }
            let point = event.locationInWindow
            let local = convert(point, from: nil)
            let spot = target === owner ? spots.tools.first(where: { $0.value.contains(local) && layout.bottom.indices.contains($0.key) }) : nil
            if !menus, let spot {
                return drag(layout.bottom[spot.key], at: BarSlot(bar: .bottom, index: spot.key), from: self, frame: spot.value, on: self, disc: StatusBar.button, event)
            }
            if menus, target === owner, spots.bar?.contains(local) == true {
                let slot = spot.map { BarSlot(bar: .bottom, index: $0.key) }
                let menu = BarMenus.menu(
                    tool: slot.map { layout.bottom[$0.index] }, layout: layout, show: ViewToolsOptions.toolbarShow.read(defaults), defaults: defaults, in: .bottom, at: slot
                ) { [weak self] in
                    self?.customizer?.open()
                }
                popUp(menu, event, self)
                return nil
            }
            guard let toolbar = owner.toolbar, toolbar.isVisible, target !== owner || point.y > owner.contentLayoutRect.maxY,
                  let root = target.contentView?.superview, let hit = root.hitTest(point) else { return event }
            let accessories = owner.styleMask.contains(.titled) ? owner.titlebarAccessoryViewControllers.map(\.view) : []
            guard !sequence(first: hit, next: \.superview).contains(where: { $0 is NSSearchField || $0 is NSText }),
                  !accessories.contains(where: { hit.isDescendant(of: $0) }) else { return event }
            let item = toolbar.items.first { $0.view.map { hit.isDescendant(of: $0) } ?? false }
            let tool = item.flatMap { ViewerToolbar.Item(rawValue: $0.itemIdentifier.rawValue) }.flatMap { BarTool(item: $0) }
            let space = item == nil ? spaceSlot(at: target.convertPoint(toScreen: point), in: toolbar) : nil
            guard menus else {
                if let space {
                    let local = hit.convert(point, from: nil)
                    let frame = NSRect(x: local.x - StatusBar.space / 2, y: hit.bounds.minY, width: StatusBar.space, height: hit.bounds.height)
                    return drag(layout.top[space.index], at: space, from: hit, frame: frame, on: root, disc: Self.disc, event)
                }
                guard let view = item?.view, let tool, layout.slot(of: tool) != nil else { return event }
                let viewers = toolbar.items.filter { tool.items.map(\.rawValue).contains($0.itemIdentifier.rawValue) }.compactMap { $0.view?.superview }
                let span = viewers.map { $0.convert($0.bounds, to: nil) }.reduce(NSRect?.none) { $0?.union($1) ?? $1 }
                guard toolbar.displayMode == .iconAndLabel, let viewer = view.superview, let span else {
                    return drag(tool, from: view, frame: view.bounds, width: span?.width, on: root, disc: Self.disc, event)
                }
                let face = view.convert(view.bounds, to: nil)
                let shown = viewer.convert(viewer.bounds, to: nil)
                let labelled = NSRect(x: shown.minX, y: shown.minY, width: shown.width, height: face.maxY - shown.minY)
                return drag(tool, from: viewer, frame: viewer.convert(labelled, from: nil), width: span.width, on: root, disc: Self.disc, event)
            }
            let menu = BarMenus.menu(tool: space.map { layout.top[$0.index] } ?? tool, layout: layout, show: ViewToolsOptions.toolbarShow.read(defaults), defaults: defaults, at: space) { [weak self] in
                self?.customizer?.open()
            }
            popUp(menu, event, hit)
            return nil
        }

        private func spaceSlot(at screen: NSPoint, in toolbar: NSToolbar) -> BarSlot? {
            let shown = toolbar.visibleItems ?? []
            let mids = layout.top.map { Self.mid(of: $0, in: shown) }
            let before = mids.lastIndex { $0.map { BarMenus.mirrored ? $0 > screen.x : $0 < screen.x } ?? false }
            let after = mids.indices.first { $0 > (before ?? -1) && mids[$0] != nil }
            guard let before, let after else { return nil }
            return ((before + 1)..<after).first { layout.top[$0].isSpace }.map { BarSlot(bar: .top, index: $0) }
        }

        private func drag(_ tool: BarTool, at slot: BarSlot? = nil, from view: NSView, frame: NSRect, width: CGFloat? = nil, on root: NSView, disc: CGFloat, _ event: NSEvent) -> NSEvent? {
            let board = NSPasteboardItem()
            board.setString(tool.rawValue, forType: BarDragRow.RowView.type)
            let item = NSDraggingItem(pasteboardWriter: board)
            let image = picture(frame, in: view, disc: disc)
            let shown = root.convert(frame, from: view)
            let size = image?.size ?? shown.size
            item.setDraggingFrame(NSRect(x: shown.midX - size.width / 2, y: shown.midY - size.height / 2, width: size.width, height: size.height), contents: image)
            dragged = tool
            from = slot
            span = width
            press = event.window?.convertPoint(toScreen: event.locationInWindow)
            beginDrag(root, item, event, self)
            return nil
        }

        private func picture(_ frame: NSRect, in view: NSView, disc: CGFloat) -> NSImage? {
            guard let host = view === self ? window?.contentView : view else { return nil }
            let shown = host.convert(frame, from: view)
            guard let rep = host.bitmapImageRepForCachingDisplay(in: shown) else { return nil }
            host.cacheDisplay(in: shown, to: rep)
            let shot = NSImage(size: shown.size)
            shot.addRepresentation(rep)
            let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let renderer = ImageRenderer(content: Image(nsImage: shot)
                .frame(width: max(shown.width, disc), height: max(shown.height, disc))
                .clipShape(RoundedRectangle(cornerRadius: disc / 2))
                .background { RoundedRectangle(cornerRadius: disc / 2).fill(Color(white: dark ? 70.0 / 255 : 1, opacity: 0.96)).shadow(color: Color(white: 0, opacity: 0.3), radius: 7, x: 0, y: 6) }
                .overlay { RoundedRectangle(cornerRadius: disc / 2).strokeBorder(Color(white: 1, opacity: dark ? 0.22 : 0.8), lineWidth: 0.5) }
                .padding(Self.reach))
            renderer.scale = window?.backingScaleFactor ?? 2
            return renderer.nsImage
        }

        func onScreen(_ rect: NSRect) -> NSRect? {
            window?.convertToScreen(convert(rect, to: nil))
        }

        func gap(at point: NSPoint) -> BarSlot? {
            guard let owner = window else { return nil }
            let mids = frozen ?? geometry()
            if let toolbar = owner.toolbar, toolbar.isVisible {
                let shown = toolbar.visibleItems ?? []
                let band = shown.lazy.compactMap(\.view?.window).first { $0 !== owner }?.frame ?? owner.convertToScreen(NSRect(
                    x: 0, y: owner.contentLayoutRect.maxY, width: owner.frame.width, height: owner.frame.height - owner.contentLayoutRect.maxY
                ))
                if band.contains(point) {
                    let left = mids.top.lastIndex { $0.map { BarMenus.mirrored ? $0 > point.x : $0 < point.x } ?? false }
                    return BarSlot(bar: .top, index: left.map { $0 + 1 } ?? 0)
                }
            }
            guard let bar = spots.bar.flatMap(onScreen), bar.contains(point) else { return nil }
            return BarSlot(bar: .bottom, index: BarDrag.gap(at: point.x, mids: mids.bottom, mirrored: false))
        }

        private func geometry() -> (top: [CGFloat?], bottom: [CGFloat]) {
            let shown = window?.toolbar?.visibleItems ?? []
            return (layout.top.map { Self.mid(of: $0, in: shown) }, spots.tools.values.compactMap { onScreen($0)?.midX })
        }

        private func origin(in current: BarLayout) -> BarSlot? {
            from.flatMap { slot in current[slot.bar].indices.contains(slot.index) && current[slot.bar][slot.index] == dragged ? slot : nil }
                ?? dragged.flatMap(current.slot(of:))
        }

        private static func mid(of tool: BarTool, in items: [NSToolbarItem]) -> CGFloat? {
            let ids = tool.items.map(\.rawValue)
            let frames = items.filter { ids.contains($0.itemIdentifier.rawValue) }.compactMap { item -> NSRect? in
                guard let view = item.view, let window = view.window, view.bounds.width >= 1 else { return nil }
                return window.convertToScreen(view.convert(view.bounds, to: nil))
            }
            guard let low = frames.map(\.minX).min(), let high = frames.map(\.maxX).max() else { return nil }
            return (low + high) / 2
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .move
        }

        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
            session.animatesToStartingPositionsOnCancelOrFail = false
        }

        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
            if frozen == nil, let press, hypot(screenPoint.x - press.x, screenPoint.y - press.y) > GalleryDrag.threshold { frozen = geometry() }
            let gap = gap(at: screenPoint)
            (gap == nil ? NSCursor.disappearingItem : NSCursor.arrow).set()
            guard frozen != nil, let tool = dragged, let slot = origin(in: layout) else { return }
            let lift = BarLift(tool: tool, from: slot, gap: gap, width: span)
            if customizer?.lift != lift { customizer?.lift = lift }
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            defer {
                dragged = nil
                from = nil
                span = nil
                press = nil
                frozen = nil
                if customizer?.lift != nil { customizer?.lift = nil }
            }
            let current = layout
            guard let slot = origin(in: current),
                  let moved = BarDrag.result(current, from: .placed(slot), BarDrag.end(currentEvent(), buttons: buttons(), over: gap(at: screenPoint))) else { return }
            defaults.set(moved.rawValue, forKey: ViewToolsOptions.barLayout.key)
        }
    }
}

extension View {
    func barMenus(defaults: UserDefaults, customizer: BarCustomizer) -> some View {
        coordinateSpace(name: BarMenus.space)
            .backgroundPreferenceValue(StatusBar.Spots.self) { BarMenus(defaults: defaults, customizer: customizer, spots: $0) }
    }
}
