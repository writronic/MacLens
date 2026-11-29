import AppKit
import CoreGraphics

nonisolated enum WheelAction: Equatable {
    case zoom
    case scroll
    case step(Int)
    case perform(Action)
    case pass
}

extension PictureScroller {
    var canPan: Bool { pans(vertically: true) || pans(vertically: false) }

    var cursor: NSCursor? {
        if grip != nil { return .closedHand }
        return canPan && !isFrozen ? .openHand : nil
    }

    func pans(vertically: Bool) -> Bool {
        let visible = contentView.bounds.size
        let size = canvas.frame.size
        let spare = vertically ? size.height - visible.height : size.width - visible.width
        return shown != nil && spare * magnification * scale > 0.5
    }

    func wheelAction(for event: NSEvent) -> WheelAction {
        guard shown != nil else { return .pass }
        guard WheelSource.classify(event, scrolling: scrolling) == .mouseWheel else {
            if event.modifierFlags.contains(.command), !isFrozen { return .zoom }
            return canPan && !isFrozen ? .scroll : .pass
        }
        let action = notch(event)
        if action == .zoomIn || action == .zoomOut { return isFrozen ? .pass : .zoom }
        if pans(vertically: abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)) { return isFrozen ? .pass : .scroll }
        guard event.phase.isEmpty, event.momentumPhase.isEmpty, let bound = action else { return .pass }
        switch bound {
        case .next: return .step(1)
        case .previous: return .step(-1)
        default: return .perform(bound)
        }
    }

    func notch(_ event: NSEvent) -> Action? {
        let delta = event.scrollingDeltaY
        guard delta != 0, abs(delta) >= abs(event.scrollingDeltaX) else { return nil }
        return keymap.action(for: .mouse(delta > 0 ? .scrollUp : .scrollDown, Trigger.modifiers(event.modifierFlags)))
    }

    override func scrollWheel(with event: NSEvent) {
        if pointer.swiped(event, on: self) { return }
        switch wheelAction(for: event) {
        case .zoom: zoomWheel(event, at: canvas.convert(event.locationInWindow, from: nil))
        case .scroll: super.scrollWheel(with: event)
        case .step(let offset): if notches.takes(event) { stepPicture(offset) }
        case .perform(let action): if notches.takes(event) { performAction(action, event.timestamp) }
        case .pass: nextResponder?.scrollWheel(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        pointer.pressed(event, on: self)
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        pointer.dragged()
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        pointer.released(event, on: self)
        super.mouseUp(with: event)
    }

    override func rotate(with event: NSEvent) {
        guard shown != nil, !isLive else { return }
        twist(by: -Double(event.rotation))
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { settleTwist() }
    }

    override func smartMagnify(with event: NSEvent) {
        if !isFrozen { super.smartMagnify(with: event) }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2, canPan, !isFrozen else { return super.otherMouseDown(with: event) }
        AutoScroll.start(on: self, at: event.locationInWindow)
    }

    func zoomWheel(_ event: NSEvent, at point: CGPoint) {
        let delta = event.scrollingDeltaY
        guard delta != 0, event.momentumPhase.isEmpty else { return }
        let bound = notch(event)
        let zoomingIn = bound == .zoomIn || bound != .zoomOut && delta > 0
        let target = event.hasPreciseScrollingDeltas
            ? ZoomMath.swiped(zoomTarget, delta: zoomingIn ? abs(delta) : -abs(delta), speed: CGFloat(options.speed), fit: fit)
            : ZoomMath.stepped(zoomTarget, zoomingIn: zoomingIn, fit: fit, percent: CGFloat(options.step))
        zoom(to: target, holding: point)
    }

    func drag(to point: NSPoint) {
        guard let grip else { return }
        var rect = contentView.bounds
        rect.origin.x = grip.origin.x - (point.x - grip.window.x) / magnification
        rect.origin.y = grip.origin.y + (point.y - grip.window.y) / magnification
        reveal(rect)
    }

    func doubleClicked() {
        switch options.doubleClick {
        case .zoomToFit, .fitOrActualSize:
            guard !isFrozen else { return }
            zoom(to: options.doubleClick == .fitOrActualSize && isFitted ? 1 : fit)
            changed()
        case .fullScreen: enterFullScreen()
        case .nothing: break
        }
    }

    func page(by direction: CGFloat) -> Bool {
        guard pans(vertically: true) else { return false }
        var rect = contentView.bounds
        rect.origin.y += direction * rect.height * 0.9
        return reveal(rect)
    }

    func pan(by direction: CGPoint) -> Bool {
        guard !isFrozen, pans(vertically: direction.y != 0) else { return false }
        var rect = contentView.bounds
        rect.origin.x += direction.x * 80 / magnification
        rect.origin.y += direction.y * 80 / magnification
        return reveal(rect)
    }

    func scrollToEnd(bottom: Bool) -> Bool {
        guard pans(vertically: true) else { return false }
        var rect = contentView.bounds
        rect.origin.y = bottom ? canvas.frame.height : 0
        reveal(rect)
        return true
    }

    @discardableResult
    func reveal(_ rect: NSRect) -> Bool {
        let before = contentView.bounds.origin
        contentView.scroll(to: contentView.constrainBoundsRect(rect).origin)
        reflectScrolledClipView(contentView)
        return contentView.bounds.origin != before
    }
}

extension PictureCanvas {
    private var scroller: PictureScroller? { enclosingScrollView as? PictureScroller }

    override func mouseDown(with event: NSEvent) {
        guard let scroller, scroller.shown != nil else { return super.mouseDown(with: event) }
        if event.modifierFlags.contains(.control), let menu = scroller.menu(for: event) {
            return scroller.showMenu(menu, event, self)
        }
        scroller.dragPress = event.clickCount == 1 ? event : nil
        if event.clickCount == 2 {
            scroller.pointer.cancel()
            return scroller.doubleClicked()
        }
        guard event.clickCount == 1, scroller.canPan else { return scroller.mouseDown(with: event) }
        guard !scroller.isFrozen else { return }
        scroller.grip = (event.locationInWindow, scroller.contentView.bounds.origin)
        window?.invalidateCursorRects(for: self)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let scroller else { return super.mouseDragged(with: event) }
        guard scroller.grip != nil else {
            return scroller.fileDrag(scroller, event) ? () : scroller.mouseDragged(with: event)
        }
        scroller.drag(to: event.locationInWindow)
    }

    override func mouseUp(with event: NSEvent) {
        guard let scroller else { return super.mouseUp(with: event) }
        guard scroller.grip != nil else { return scroller.mouseUp(with: event) }
        scroller.grip = nil
        window?.invalidateCursorRects(for: self)
        (scroller.cursor ?? .arrow).set()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        scroller?.menu(for: event)
    }

    override func resetCursorRects() {
        guard let cursor = scroller?.cursor else { return }
        addCursorRect(visibleRect, cursor: cursor)
    }
}
