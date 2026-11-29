import AppKit
import Foundation
import SwiftUI

nonisolated enum BarDrag {
    nonisolated enum Source: Equatable, Sendable {
        case tray(BarTool)
        case placed(BarSlot)
        case defaultSet
    }

    nonisolated enum End: Equatable, Sendable {
        case drop(BarSlot)
        case outside
        case escape
    }

    static func result(_ layout: BarLayout, from source: Source, _ end: End) -> BarLayout? {
        let moved: BarLayout?
        switch (source, end) {
        case (_, .escape), (.tray, .outside), (.defaultSet, .outside):
            moved = nil
        case (.defaultSet, .drop):
            moved = .standard
        case (.placed(let slot), .outside):
            moved = layout.removing(slot)
        case (.placed(let slot), .drop(let gap)):
            moved = layout.moving(from: slot, to: BarSlot(bar: gap.bar, index: gap.bar == slot.bar && gap.index > slot.index ? gap.index - 1 : gap.index))
        case (.tray(let tool), .drop(let gap)):
            if let slot = layout.slot(of: tool) { return result(layout, from: .placed(slot), end) }
            var placed = layout
            placed[gap.bar].insert(tool, at: min(max(gap.index, 0), placed[gap.bar].count))
            moved = placed
        }
        return moved == layout ? nil : moved
    }

    static func end(_ event: NSEvent?, buttons: Int, over slot: BarSlot?) -> End {
        if buttons & 1 != 0 || (event?.type == .keyDown && event?.keyCode == 53) { return .escape }
        return slot.map(End.drop) ?? .outside
    }

    static func gap(at x: CGFloat, mids: [CGFloat], mirrored: Bool) -> Int {
        mids.filter { mirrored ? $0 > x : $0 < x }.count
    }
}

nonisolated struct BarLift: Equatable, Sendable {
    let tool: BarTool
    let from: BarSlot
    var gap: BarSlot?
    var width: CGFloat?

    func holds(in layout: BarLayout) -> Bool {
        layout[from.bar].indices.contains(from.index) && layout[from.bar][from.index] == tool
    }
}

struct BarDragRow: NSViewRepresentable {
    nonisolated enum Place: Hashable, Sendable {
        case tray, bar(BarSlot.Bar), defaultSet
    }

    struct Frames: PreferenceKey {
        static let defaultValue: [Int: CGRect] = [:]
        static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
    }

    let place: Place
    let defaults: UserDefaults
    let frames: [Int: CGRect]
    let mirrored: Bool
    let image: (BarDrag.Source) -> NSImage?
    let hover: (Int?) -> Void

    func makeNSView(context: Context) -> RowView {
        let view = RowView()
        if case .bar = place { view.registerForDraggedTypes([RowView.type]) }
        return view
    }

    func updateNSView(_ view: RowView, context: Context) {
        view.place = place
        view.defaults = defaults
        view.frames = frames
        view.mirrored = mirrored
        view.image = image
        view.hover = hover
    }

    final class RowView: NSView, NSDraggingSource {
        static let type = NSPasteboard.PasteboardType("com.writronic.maclens.bar-tool")
        static let edge: CGFloat = 24

        var place = Place.tray
        var defaults = UserDefaults.standard
        var frames: [Int: CGRect] = [:]
        var mirrored = false
        var image: (BarDrag.Source) -> NSImage? = { _ in nil }
        var hover: (Int?) -> Void = { _ in }
        var currentEvent: () -> NSEvent? = { NSApp.currentEvent }
        var buttons: () -> Int = { NSEvent.pressedMouseButtons }
        var beginDrag: (NSDraggingItem, NSEvent, RowView) -> Void = { _ = $2.beginDraggingSession(with: [$0], event: $1, source: $2) }
        var popUp: (NSMenu, NSPoint, NSView) -> Void = { $0.popUp(positioning: nil, at: $1, in: $2) }
        private(set) var dragged: BarDrag.Source?
        fileprivate weak var over: RowView?
        private var pressed: (index: Int, event: NSEvent)?
        private var entered: (frames: [Int: CGRect], origin: CGFloat)?
        private weak var scroller: NSScrollView?

        override var isFlipped: Bool { true }

        private var layout: BarLayout { ViewToolsOptions.barLayout.read(defaults) }

        private func tile(at point: NSPoint) -> Int? {
            if place == .defaultSet { return bounds.contains(point) ? 0 : nil }
            return frames.first { $0.value.contains(point) }?.key
        }

        private func source(_ index: Int) -> BarDrag.Source {
            switch place {
            case .tray: .tray(BarLayout.tray[index])
            case .bar(let bar): .placed(BarSlot(bar: bar, index: index))
            case .defaultSet: .defaultSet
            }
        }

        private func write(_ layout: BarLayout?) {
            guard let layout else { return }
            defaults.set(layout.rawValue, forKey: ViewToolsOptions.barLayout.key)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = currentEvent(), event.type == .leftMouseDown, !event.modifierFlags.contains(.control), let superview,
                  tile(at: convert(point, from: superview)) != nil else { return nil }
            return self
        }

        override func mouseDown(with event: NSEvent) {
            pressed = tile(at: convert(event.locationInWindow, from: nil)).map { ($0, event) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = pressed,
                  hypot(event.locationInWindow.x - start.event.locationInWindow.x, event.locationInWindow.y - start.event.locationInWindow.y) > GalleryDrag.threshold
            else { return }
            pressed = nil
            let source = source(start.index)
            guard let picture = image(source) else { return }
            let board = NSPasteboardItem()
            board.setString(String(describing: source), forType: Self.type)
            let item = NSDraggingItem(pasteboardWriter: board)
            item.setDraggingFrame(NSRect(origin: (place == .defaultSet ? bounds : frames[start.index] ?? .zero).origin, size: picture.size), contents: picture)
            dragged = source
            beginDrag(item, start.event, self)
        }

        override func mouseUp(with event: NSEvent) {
            defer { pressed = nil }
            guard let index = pressed?.index, let frame = frames[index] else { return }
            let tool: BarTool?
            var slot: BarSlot?
            switch source(index) {
            case .tray(let tray): tool = tray
            case .placed(let placed):
                slot = placed
                tool = layout[placed.bar].indices.contains(placed.index) ? layout[placed.bar][placed.index] : nil
            case .defaultSet: tool = nil
            }
            guard let tool else { return }
            popUp(CustomizeSheet.menu(tool, inTray: place == .tray, at: slot, in: defaults), NSPoint(x: frame.minX, y: frame.maxY), self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .move]
        }

        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
            if case .placed = dragged { session.animatesToStartingPositionsOnCancelOrFail = false }
        }

        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
            guard case .placed = dragged, over == nil else { return }
            NSCursor.disappearingItem.set()
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            defer {
                dragged = nil
                over = nil
            }
            guard operation.isEmpty, let source = dragged else { return }
            write(BarDrag.result(layout, from: source, BarDrag.end(currentEvent(), buttons: buttons(), over: nil)))
        }

        private var origin: CGFloat { scroller?.contentView.bounds.minX ?? 0 }

        private func gap(at location: NSPoint) -> Int {
            let shift = entered.map { origin - $0.origin } ?? 0
            return BarDrag.gap(at: convert(location, from: nil).x + shift, mids: (entered?.frames ?? frames).values.map(\.midX), mirrored: mirrored)
        }

        private static func scroller(in view: NSView?, inside frame: NSRect) -> NSScrollView? {
            guard let view else { return nil }
            if let scroll = view as? NSScrollView, frame.contains(scroll.convert(scroll.bounds, to: nil)) { return scroll }
            return view.subviews.lazy.compactMap { scroller(in: $0, inside: frame) }.first
        }

        private func autoscroll(at location: NSPoint) {
            guard let scroller else { return }
            let clip = scroller.contentView
            let x = clip.convert(location, from: nil).x
            let visible = clip.bounds
            let step = max(0, x - (visible.maxX - Self.edge)) + min(0, x - (visible.minX + Self.edge))
            guard step != 0 else { return }
            let target = clip.constrainBoundsRect(visible.offsetBy(dx: step, dy: 0)).origin
            guard target.x != visible.minX else { return }
            clip.scroll(to: target)
            scroller.reflectScrolledClipView(clip)
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            scroller = Self.scroller(in: window?.contentView, inside: convert(bounds, to: nil).insetBy(dx: -1, dy: -1))
            entered = (frames, origin)
            return draggingUpdated(sender)
        }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard let source = sender.draggingSource as? RowView, let dragged = source.dragged, case .bar(let bar) = place else { return [] }
            source.over = self
            autoscroll(at: sender.draggingLocation)
            hover(gap(at: sender.draggingLocation))
            switch dragged {
            case .placed(let slot): return slot.bar == bar ? .move : .copy
            case .tray(let tool): return layout.slot(of: tool)?.bar == bar ? .move : .copy
            case .defaultSet: return .copy
            }
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            leave(sender)
        }

        override func draggingEnded(_ sender: any NSDraggingInfo) {
            leave(sender)
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            defer { leave(sender) }
            guard let dragged = (sender.draggingSource as? RowView)?.dragged, case .bar(let bar) = place else { return false }
            write(BarDrag.result(layout, from: dragged, .drop(BarSlot(bar: bar, index: gap(at: sender.draggingLocation)))))
            return true
        }

        private func leave(_ sender: (any NSDraggingInfo)?) {
            entered = nil
            hover(nil)
            if let source = sender?.draggingSource as? RowView, source.over === self { source.over = nil }
        }
    }
}
