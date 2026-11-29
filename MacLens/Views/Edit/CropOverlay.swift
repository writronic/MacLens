import AppKit
import CoreGraphics
import Foundation
import QuartzCore

final class CropOverlay: NSView {
    static let handleSide: CGFloat = 9
    static let grabMargin: CGFloat = 4
    static let labelHeight: CGFloat = 17
    static let labelGap: CGFloat = 6
    static let labelPadding: CGFloat = 6

    private struct Drag {
        let handle: CropGeometry.Handle?
        let start: CGRect
        let from: CGPoint
        var location: CGPoint
    }

    private weak var edit: EditModel?
    private weak var scroller: PictureScroller?
    private weak var restoring: NSResponder?
    private let dimLayer = CAShapeLayer()
    private let outerEdgeLayer = CAShapeLayer()
    private let innerEdgeLayer = CAShapeLayer()
    private let thirdsLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let badge = CALayer()
    private let text = CATextLayer()
    private var drag: Drag?
    private var gesture: Any?
    private(set) var boxFrame = CGRect.zero
    private(set) var handleFrames: [CropGeometry.Handle: CGRect] = [:]
    private(set) var labelFrame = CGRect.zero
    private(set) var labelText = ""
    private var labelWidth: CGFloat = 0

    static func attach(to scroller: PictureScroller, edit: EditModel) -> CropOverlay {
        let overlay = CropOverlay(edit: edit, scroller: scroller)
        overlay.frame = scroller.bounds
        overlay.autoresizingMask = [.width, .height]
        scroller.addSubview(overlay, positioned: .above, relativeTo: nil)
        let center = NotificationCenter.default
        center.addObserver(overlay, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroller.contentView)
        center.addObserver(overlay, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: scroller.canvas)
        overlay.refresh()
        overlay.restoring = overlay.window?.firstResponder
        overlay.window?.makeFirstResponder(overlay)
        return overlay
    }

    private init(edit: EditModel, scroller: PictureScroller) {
        self.edit = edit
        self.scroller = scroller
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        dressLayers()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Crop", table: "Edit"))
    }

    required init?(coder: NSCoder) { nil }

    private func dressLayers() {
        let black = { (alpha: CGFloat) in CGColor(gray: 0, alpha: alpha) }
        let white = { (alpha: CGFloat) in CGColor(gray: 1, alpha: alpha) }
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = black(0.5)
        for (edge, color) in [(outerEdgeLayer, black(0.25)), (innerEdgeLayer, white(1))] {
            edge.fillColor = nil
            edge.strokeColor = color
            edge.lineWidth = 1
        }
        thirdsLayer.fillColor = nil
        thirdsLayer.strokeColor = white(0.5)
        thirdsLayer.lineWidth = 0.5
        handlesLayer.fillColor = white(1)
        handlesLayer.strokeColor = black(0.3)
        handlesLayer.lineWidth = 0.5
        handlesLayer.shadowColor = black(1)
        handlesLayer.shadowOpacity = 0.3
        handlesLayer.shadowOffset = CGSize(width: 0, height: -1)
        handlesLayer.shadowRadius = 1
        badge.backgroundColor = black(0.6)
        badge.cornerRadius = 4
        badge.addSublayer(text)
        text.isWrapped = false
        for sublayer in [dimLayer, outerEdgeLayer, innerEdgeLayer, thirdsLayer, handlesLayer, badge] { layer?.addSublayer(sublayer) }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {}

    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return handle(at: local) != nil || boxFrame.contains(local) ? self : nil
    }

    private func handle(at point: CGPoint) -> CropGeometry.Handle? {
        handleFrames.filter { $0.value.insetBy(dx: -Self.grabMargin, dy: -Self.grabMargin).contains(point) }
            .min { hypot($0.value.midX - point.x, $0.value.midY - point.y) < hypot($1.value.midX - point.x, $1.value.midY - point.y) }?.key
    }

    func leave() {
        NotificationCenter.default.removeObserver(self)
        let window = window
        let holdsKeys = window?.firstResponder === self
        removeFromSuperview()
        if holdsKeys, let restoring { window?.makeFirstResponder(restoring) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let gesture { NSEvent.removeMonitor(gesture) }
        gesture = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        guard let window else {
            edit?.cancelCrop()
            return
        }
        gesture = NSEvent.addLocalMonitorForEvents(matching: .rotate) { [weak self] event in
            event.window === self?.window ? nil : event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(closing), name: NSWindow.willCloseNotification, object: window)
        applyScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyScale()
        refresh()
    }

    private func applyScale() {
        let scale = window?.backingScaleFactor ?? 1
        for sublayer in [dimLayer, outerEdgeLayer, innerEdgeLayer, thirdsLayer, handlesLayer, badge, text] { sublayer.contentsScale = scale }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refresh()
    }

    @objc private func moved(_ notification: Notification) { refresh() }

    @objc private func closing(_ notification: Notification) { edit?.cancelCrop() }

    func refresh() {
        guard let crop = edit?.crop, let canvas = scroller?.canvas else { return }
        let box = backingAlignedRect(boxRect(of: crop, on: canvas), options: .alignAllEdgesNearest)
        let changed = box != boxFrame
        place(box)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        draw(box, picture: convert(canvas.bounds, from: canvas))
        placeLabel(for: crop, above: box)
        CATransaction.commit()
        if changed { window?.invalidateCursorRects(for: self) }
    }

    private func place(_ box: CGRect) {
        boxFrame = box
        let circle = { [self] (x: CGFloat, y: CGFloat) in
            let side = Self.handleSide
            return backingAlignedRect(
                CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side),
                options: [.alignMinXNearest, .alignMinYNearest, .alignWidthNearest, .alignHeightNearest]
            )
        }
        handleFrames = [
            .topLeft: circle(box.minX, box.maxY), .top: circle(box.midX, box.maxY), .topRight: circle(box.maxX, box.maxY),
            .right: circle(box.maxX, box.midY), .bottomRight: circle(box.maxX, box.minY), .bottom: circle(box.midX, box.minY),
            .bottomLeft: circle(box.minX, box.minY), .left: circle(box.minX, box.midY),
        ]
    }

    private func boxRect(of crop: CropGeometry, on canvas: PictureCanvas) -> CGRect {
        let shown = crop.shownBox
        let size = crop.shownSize
        let bounds = canvas.bounds.size
        return convert(
            CGRect(
                x: shown.minX / size.width * bounds.width, y: shown.minY / size.height * bounds.height,
                width: shown.width / size.width * bounds.width, height: shown.height / size.height * bounds.height
            ),
            from: canvas
        )
    }

    private func draw(_ box: CGRect, picture: CGRect) {
        let outside = CGMutablePath()
        outside.addRect(picture)
        outside.addRect(box)
        dimLayer.path = outside
        outerEdgeLayer.path = CGPath(rect: box.insetBy(dx: -0.5, dy: -0.5), transform: nil)
        innerEdgeLayer.path = CGPath(rect: box.insetBy(dx: 0.5, dy: 0.5), transform: nil)
        let circles = CGMutablePath()
        for frame in handleFrames.values { circles.addEllipse(in: frame) }
        handlesLayer.path = circles
        handlesLayer.shadowPath = circles
        thirdsLayer.path = drag != nil ? Self.thirds(of: box) : nil
    }

    private static func thirds(of box: CGRect) -> CGPath {
        let lines = CGMutablePath()
        for part in [CGFloat(1), 2] {
            let x = box.minX + box.width * part / 3
            let y = box.minY + box.height * part / 3
            lines.move(to: CGPoint(x: x, y: box.minY))
            lines.addLine(to: CGPoint(x: x, y: box.maxY))
            lines.move(to: CGPoint(x: box.minX, y: y))
            lines.addLine(to: CGPoint(x: box.maxX, y: y))
        }
        return lines
    }

    private func placeLabel(for crop: CropGeometry, above box: CGRect) {
        let shown = crop.shownBox
        let format = String(localized: "%1$lld × %2$lld pixels", table: "Edit")
        let string = String(format: format, Int64(shown.width), Int64(shown.height))
        if string != labelText {
            labelText = string
            let attributed = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
            text.string = attributed
            labelWidth = attributed.size().width.rounded(.up)
            setAccessibilityValue(string)
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
        let width = labelWidth + 2 * Self.labelPadding
        let room = box.maxY + Self.labelGap + Self.labelHeight <= bounds.maxY
        let y = room ? box.maxY + Self.labelGap : box.maxY - Self.labelGap - Self.labelHeight
        let x = min(max(box.midX - width / 2, bounds.minX), bounds.maxX - width)
        labelFrame = backingAlignedRect(CGRect(x: x, y: y, width: width, height: Self.labelHeight), options: .alignAllEdgesNearest)
        badge.frame = labelFrame
        text.frame = CGRect(x: Self.labelPadding, y: 2, width: labelWidth, height: Self.labelHeight - 4)
    }

    override func resetCursorRects() {
        addCursorRect(boxFrame, cursor: .openHand)
        for (handle, frame) in handleFrames {
            let cursor: NSCursor = handle.isCorner ? .crosshair : handle == .left || handle == .right ? .resizeLeftRight : .resizeUpDown
            addCursorRect(frame.insetBy(dx: -Self.grabMargin, dy: -Self.grabMargin), cursor: cursor)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return super.keyDown(with: event) }
        let step = event.modifierFlags.contains(.shift) ? CropGeometry.bigNudge : CropGeometry.nudge
        switch event.specialKey {
        case .leftArrow?: edit?.changeCrop { $0.nudge(x: -step, y: 0) }
        case .rightArrow?: edit?.changeCrop { $0.nudge(x: step, y: 0) }
        case .upArrow?: edit?.changeCrop { $0.nudge(x: 0, y: -step) }
        case .downArrow?: edit?.changeCrop { $0.nudge(x: 0, y: step) }
        case .carriageReturn?, .enter?: edit?.applyCrop()
        default: super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let crop = edit?.crop else { return super.mouseDown(with: event) }
        drag = Drag(handle: handle(at: point), start: crop.box, from: shownPixel(event.locationInWindow, on: crop), location: event.locationInWindow)
        window?.makeFirstResponder(self)
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        drag?.location = event.locationInWindow
        followDrag(square: event.modifierFlags.contains(.shift))
    }

    override func flagsChanged(with event: NSEvent) {
        followDrag(square: event.modifierFlags.contains(.shift))
        super.flagsChanged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        refresh()
    }

    private func followDrag(square: Bool) {
        guard let drag, let edit, let crop = edit.crop else { return }
        let now = shownPixel(drag.location, on: crop)
        let delta = CGSize(width: now.x - drag.from.x, height: now.y - drag.from.y)
        edit.changeCrop {
            if let handle = drag.handle {
                $0.resize(from: drag.start, handle: handle, by: delta, square: square)
            } else {
                $0.move(from: drag.start, by: delta)
            }
        }
    }

    private func shownPixel(_ location: CGPoint, on crop: CropGeometry) -> CGPoint {
        guard let canvas = scroller?.canvas, canvas.bounds.width > 0, canvas.bounds.height > 0 else { return .zero }
        let point = canvas.convert(location, from: nil)
        return CGPoint(x: point.x / canvas.bounds.width * crop.shownSize.width, y: point.y / canvas.bounds.height * crop.shownSize.height)
    }
}
