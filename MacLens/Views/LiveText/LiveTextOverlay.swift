import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import VisionKit

final class LiveTextOverlay: NSView, ImageAnalysisOverlayViewDelegate {
    let overlay = ImageAnalysisOverlayView(frame: .zero)
    let model: LiveTextModel
    private(set) weak var scroller: PictureScroller?
    private(set) var contents = CGRect.zero
    private(set) var updates = 0

    init(model: LiveTextModel) {
        self.model = model
        super.init(frame: .zero)
        overlay.delegate = self
        overlay.preferredInteractionTypes = .automatic
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        model.landed = { [weak self] _ in self?.refreshAnalysis() }
    }

    required init?(coder: NSCoder) { nil }

    static func follow(
        _ scroller: PictureScroller, showing decoded: DecodedImage, for request: ImageRequest, turned orientation: Orientation,
        model: @autoclosure () -> LiveTextModel = LiveTextModel()
    ) {
        guard let layer = attached(to: scroller) ?? attach(model(), to: scroller) else { return }
        layer.model.show(decoded, for: request, turned: orientation)
        layer.refreshAnalysis()
        layer.follow()
    }

    static func attached(to scroller: PictureScroller) -> LiveTextOverlay? {
        scroller.subviews.lazy.compactMap { $0 as? LiveTextOverlay }.first
    }

    private static func attach(_ model: LiveTextModel, to scroller: PictureScroller) -> LiveTextOverlay? {
        guard model.isSupported else { return nil }
        let layer = LiveTextOverlay(model: model)
        layer.scroller = scroller
        layer.frame = scroller.bounds
        layer.overlay.frame = layer.bounds
        scroller.addSubview(layer, positioned: .above, relativeTo: nil)
        scroller.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(layer, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroller.contentView)
        NotificationCenter.default.addObserver(layer, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroller)
        return layer
    }

    static func selection(in window: NSWindow?) -> ImageAnalysisOverlayView? {
        window?.contentView.flatMap(selection(under:))
    }

    static func copySelection(in window: NSWindow?, _ write: (String) -> Void) -> Bool {
        guard let overlay = selection(in: window) else { return false }
        if let text = Availability.selectedLiveText(in: overlay) {
            write(text)
        } else {
            NSSound.beep()
        }
        return true
    }

    private static func selection(under view: NSView) -> ImageAnalysisOverlayView? {
        if let layer = view as? LiveTextOverlay { return layer.overlay.hasActiveTextSelection ? layer.overlay : nil }
        return view.subviews.lazy.compactMap(selection(under:)).first
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        follow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { model.forget() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        NSApp.currentEvent.flatMap { route($0, at: point) }
    }

    func route(_ event: NSEvent, at point: NSPoint) -> NSView? {
        guard scroller?.subviews.contains(where: { $0 is CropOverlay }) != true else { return nil }
        switch event.type {
        case .rightMouseDown: return target(at: point, opensMenu: true)
        case .leftMouseDown:
            let opensMenu = event.modifierFlags.contains(.control)
            let taker = target(at: point, opensMenu: opensMenu)
            if taker == nil, !opensMenu, overlay.hasActiveTextSelection, scroller?.contentView.frame.contains(point) == true {
                overlay.resetSelection()
            }
            return taker
        default: return nil
        }
    }

    func target(at point: NSPoint, opensMenu: Bool) -> NSView? {
        guard overlay.analysis != nil, let scroller, scroller.contentView.frame.contains(point), let hit = super.hitTest(point), hit !== self else { return nil }
        let local = overlay.convert(point, from: superview)
        let asked = visionPoint(local)
        let takes = opensMenu
            ? picture(in: scroller).contains(local) && Availability.showsLiveTextMenu(overlay, at: asked)
            : overlay.hasText(at: asked) || overlay.hasSupplementaryInterface(at: asked)
                || overlay.selectableItemsHighlighted && overlay.hasInteractiveItem(at: asked)
        return takes ? hit : nil
    }

    func hasText(at point: NSPoint) -> Bool { overlay.hasText(at: visionPoint(point)) }

    private func visionPoint(_ point: NSPoint) -> NSPoint { NSPoint(x: point.x, y: overlay.bounds.height - point.y) }

    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect { contents }

    func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldShowMenuForEvent event: NSEvent, atPoint point: CGPoint) -> Bool {
        Availability.showsLiveTextMenu(overlayView, at: point)
    }

    private func follow() {
        guard let scroller else { return }
        let rect = LiveTextModel.contentsRect(canvas: picture(in: scroller), in: overlay.bounds.size)
        guard rect != contents else { return }
        contents = rect
        updates += 1
        overlay.setContentsRectNeedsUpdate()
    }

    private func picture(in scroller: PictureScroller) -> NSRect {
        let canvas = scroller.canvas
        return canvas.convert(LiveTextModel.firstPicture(in: canvas.bounds, share: scroller.firstShare, turned: scroller.orientation), to: overlay)
    }

    @objc private func moved(_ notification: Notification) { follow() }

    @objc private func resized(_ notification: Notification) {
        if let scroller { frame = scroller.bounds }
    }

    func refreshAnalysis() {
        let shown = scroller?.animationFrame == nil ? model.analysis : nil
        guard overlay.analysis !== shown else { return }
        overlay.resetSelection()
        overlay.analysis = shown
    }
}

extension ImageAnalysisOverlayView {
    var spokenSelection: String? {
        let lines = Self.selected(in: accessibilityChildren(), depth: 3)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func selected(in elements: [Any]?, depth: Int) -> [String] {
        (elements ?? []).flatMap { element -> [String] in
            if let text = (element as AnyObject).accessibilitySelectedText?() ?? nil, !text.isEmpty { return [text] }
            guard depth > 0 else { return [] }
            return selected(in: (element as? NSAccessibilityProtocol)?.accessibilityChildren(), depth: depth - 1)
        }
    }
}

@available(macOS 14, *)
extension LiveTextOverlay {
    func overlayView(_ overlayView: ImageAnalysisOverlayView, updatedMenuFor menu: NSMenu, for event: NSEvent, at point: CGPoint) -> NSMenu {
        guard let picture = scroller?.menu(for: event) else { return menu }
        return PictureMenu.merged(picture, into: menu, dropping: [ImageAnalysisOverlayView.MenuTag.copyImage, ImageAnalysisOverlayView.MenuTag.shareImage])
    }

    func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {}

    func overlayView(_ overlayView: ImageAnalysisOverlayView, needsUpdate menu: NSMenu) {}

    func overlayView(_ overlayView: ImageAnalysisOverlayView, willOpen menu: NSMenu) {}

    func overlayView(_ overlayView: ImageAnalysisOverlayView, didClose menu: NSMenu) {}

    func overlayView(_ overlayView: ImageAnalysisOverlayView, menu: NSMenu, willHighlight item: NSMenuItem?) {}
}
