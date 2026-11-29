import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import QuartzCore

final class AutoScroll {
    static private(set) var running: AutoScroll?

    let mark: AutoScrollMark
    var pointer: () -> NSPoint?
    private weak var scroller: PictureScroller?
    private let start: NSPoint
    private let picture: ImageRequest
    private var exact: CGPoint
    private var placed: CGPoint
    private var monitor: Any?
    private var ticks: AnyObject?

    private init(_ scroller: PictureScroller, at start: NSPoint, picture: ImageRequest) {
        self.scroller = scroller
        self.start = start
        self.picture = picture
        exact = scroller.contentView.bounds.origin
        placed = exact
        let symbol = switch (scroller.pans(vertically: false), scroller.pans(vertically: true)) {
        case (true, true): "arrow.up.and.down.and.arrow.left.and.right"
        case (true, false): "arrow.left.and.right"
        default: "arrow.up.and.down"
        }
        mark = AutoScrollMark(symbol: symbol)
        pointer = { [weak scroller] in
            guard let window = scroller?.window, window.isKeyWindow else { return nil }
            return window.mouseLocationOutsideOfEventStream
        }
    }

    static func start(on scroller: PictureScroller, at point: NSPoint) {
        running?.stop()
        guard let picture = scroller.shown else { return }
        let scroll = AutoScroll(scroller, at: point, picture: picture)
        guard let ticks = Availability.frameTicks(for: scroller, { [weak scroll] in scroll?.tick($0) }) else { return }
        scroll.ticks = ticks
        scroll.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak scroll] event in
            guard let scroll else { return event }
            return scroll.handle(event)
        }
        let centre = scroller.convert(point, from: nil)
        let side = AutoScrollMark.side
        scroll.mark.frame = scroller.backingAlignedRect(
            NSRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side), options: .alignAllEdgesNearest
        )
        scroller.addSubview(scroll.mark)
        running = scroll
    }

    static func speed(_ offset: CGFloat, over duration: CFTimeInterval) -> CGFloat {
        let distance = max(0, abs(offset) - 20) * 0.1 * (duration / 0.016)
        return offset < 0 ? -distance : distance
    }

    static func owns(_ event: NSEvent) -> Bool {
        guard let scroller = running?.scroller, event.window === scroller.window else { return false }
        return event.type != .keyDown || event.keyCode == 53
    }

    func handle(_ event: NSEvent) -> NSEvent? {
        guard Self.running === self else { return event }
        guard scroller != nil else {
            stop()
            return event
        }
        guard Self.owns(event) else { return event }
        stop()
        return nil
    }

    func tick(_ duration: CFTimeInterval) {
        guard Self.running === self else { return }
        guard let scroller, let pointer = pointer(), scroller.canPan, scroller.shown?.url == picture.url, scroller.shown?.page == picture.page else {
            return stop()
        }
        let bounds = scroller.contentView.bounds
        if bounds.origin != placed { exact = bounds.origin }
        let size = scroller.canvas.frame.size
        let zoom = scroller.magnification
        if scroller.pans(vertically: false) {
            exact.x = min(max(exact.x + Self.speed(pointer.x - start.x, over: duration) / zoom, 0), size.width - bounds.width)
        }
        if scroller.pans(vertically: true) {
            exact.y = min(max(exact.y + Self.speed(start.y - pointer.y, over: duration) / zoom, 0), size.height - bounds.height)
        }
        scroller.reveal(NSRect(origin: exact, size: bounds.size))
        placed = scroller.contentView.bounds.origin
    }

    func stop() {
        guard Self.running === self else { return }
        Self.running = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        ticks = nil
        mark.removeFromSuperview()
    }
}

final class AutoScrollMark: NSView {
    static let side: CGFloat = 60
    static let circle: CGFloat = 36
    let symbol: String

    init(symbol: String) {
        self.symbol = symbol
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let inset = (Self.side - Self.circle) / 2
        let circle = NSRect(x: inset, y: inset, width: Self.circle, height: Self.circle)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowBlurRadius = 8
        shadow.shadowColor = NSColor(white: 0, alpha: 0.2)
        shadow.set()
        (dark ? NSColor(white: 0, alpha: 0.5) : NSColor(white: 246 / 255, alpha: 0.84)).setFill()
        NSBezierPath(ovalIn: circle).fill()
        NSGraphicsContext.restoreGraphicsState()
        (dark ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 0, alpha: 0.12)).setStroke()
        let hairline = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25))
        hairline.lineWidth = 0.5
        hairline.stroke()
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium).applying(.init(paletteColors: [.labelColor]))
        guard let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        let size = glyph.size
        glyph.draw(in: backingAlignedRect(
            NSRect(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2, width: size.width, height: size.height), options: .alignAllEdgesNearest
        ))
    }
}
