import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import QuartzCore

final class PictureScroller: NSScrollView {
    static let vectorSide: CGFloat = 16384
    static let glideTime: TimeInterval = 0.25
    static let turnTime: TimeInterval = 0.2
    static let fadeTime: CFTimeInterval = 0.5
    static let sharpDots: CGFloat = 1.999
    static var fade: CATransition {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = fadeTime
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return fade
    }
    private(set) var shown: ImageRequest?
    private(set) var scale: CGFloat = 1 {
        didSet { if scale != oldValue { applyBackground() } }
    }
    private(set) var options = ZoomOptions()
    private(set) var isLive = false
    private(set) var reloads = 0
    private(set) var orientation = Orientation()
    private(set) var twisted = 0.0
    private(set) var animationFrame: CGImage?
    private(set) var partner: SidePartner? {
        didSet { if partner?.decoded.image !== oldValue?.decoded.image { applyBackground() } }
    }
    private var partnerDetail: CGImage?
    private var settling: CATransform3D?
    private var screen: DecodedImage? {
        didSet { if screen?.image !== oldValue?.image { applyBackground() } }
    }
    private var detail: CGImage?
    private var muted = false
    private var drawn: CGImage?
    private var gliding: CGFloat?
    private var glides = 0
    var rendered = false
    var changed: @MainActor () -> Void = {}
    var stepPicture: @MainActor (Int) -> Void = { _ in }
    var turnPicture: @MainActor (Int) -> Void = { _ in }
    var performAction: @MainActor (Action, TimeInterval) -> Void = { _, _ in }
    var notches = WheelNotches()
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var enterFullScreen: @MainActor () -> Void = {}
    var contextMenu: @MainActor (URL) -> NSMenu? = { _ in nil }
    var showMenu: @MainActor (NSMenu, NSEvent, NSView) -> Void = { NSMenu.popUpContextMenu($0, with: $1, for: $2) }
    var fileDrag: @MainActor (PictureScroller, NSEvent) -> Bool = { _, _ in false }
    var dragPress: NSEvent?
    var grip: (window: NSPoint, origin: NSPoint)?
    var keymap = Keymap()
    var scrolling = KeymapOptions.Scrolling.automatic
    var background = PictureBackground.windowColor {
        didSet { if background != oldValue { applyBackground() } }
    }
    var fillsPictureOnly = false {
        didSet { if fillsPictureOnly != oldValue { applyBackground() } }
    }
    var checkerboardOnlyBehindTransparency = true {
        didSet { if checkerboardOnlyBehindTransparency != oldValue { applyBackground() } }
    }
    var slideshow = false {
        didSet { if slideshow != oldValue { applyBackground() } }
    }
    var fadeTarget: URL?
    var isFrozen = false {
        didSet {
            allowsMagnification = !isFrozen
            if isFrozen {
                grip = nil
                isLive = false
            }
            window?.invalidateCursorRects(for: canvas)
        }
    }
    var rotates = true {
        didSet {
            guard !rotates, twisted != 0 else { return }
            twisted = 0
            set(orientation.transform, animatingFrom: canvas.face.transform)
        }
    }
    let canvas = PictureCanvas(frame: .zero)
    let pointer = PointerNavigation()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentView = CentringClipView()
        documentView = canvas
        allowsMagnification = true
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        wantsLayer = true
        drawsBackground = false
        contentView.drawsBackground = false
        applyBackground()
        contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
        center.addObserver(self, selector: #selector(pinchBegan), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
        center.addObserver(self, selector: #selector(pinchEnded), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }

    required init?(coder: NSCoder) { nil }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let shown, grip == nil else { return nil }
        pointer.cancel()
        return contextMenu(shown.url)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackground()
    }

    override func updateLayer() {
        super.updateLayer()
        applyBackground()
    }

    private static func isSolid(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: true
        default: false
        }
    }

    private var showsSolidPictures: Bool {
        guard let screen else { return false }
        return Self.isSolid(screen.image) && (partner.map { Self.isSolid($0.decoded.image) } ?? true)
    }

    private func applyBackground() {
        let window = NSColor.windowBackgroundColor
        let checkered = background == .checkerboard || background == .largeCheckerboard
        let plain = checkerboardOnlyBehindTransparency && checkered && showsSolidPictures
        let chosen = slideshow ? NSColor.black : plain ? window : background.color(scale: scale)
        let pictureOnly = fillsPictureOnly && !slideshow
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (pictureOnly ? window : chosen).cgColor
            canvas.layer?.backgroundColor = (pictureOnly ? chosen : .clear).cgColor
        }
    }

    private var pair: SidePair.Layout? {
        guard let screen, let partner else { return nil }
        return SidePair.layout(screen.pointSize, partner.decoded.pointSize)
    }

    var pictureSize: CGSize { pair?.first ?? screen?.pointSize ?? .zero }

    var firstShare: CGFloat { pair.map { $0.first.width / max($0.size.width, 1) } ?? 1 }

    var fit: CGFloat {
        let window = Self.contentSize(forFrameSize: frame.size, horizontalScrollerClass: nil, verticalScrollerClass: nil, borderType: borderType, controlSize: .regular, scrollerStyle: scrollerStyle)
        let bar = options.fit.scrolls && scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return ZoomMath.fit(canvas.frame.size, in: window, enlarges: options.enlargesSmallPictures, mode: options.fit, bar: bar)
    }

    var zoomTarget: CGFloat { gliding ?? magnification }

    var isFitted: Bool { shown != nil && ZoomMath.isFitted(magnification, fit: fit) }

    private var targetIsFitted: Bool { shown != nil && ZoomMath.isFitted(zoomTarget, fit: fit) }

    private var fitIsCovered: Bool { isFitted && options.fit == .window && !orientation.swapsSides }

    var centre: CGPoint {
        let visible = contentView.bounds
        let size = canvas.frame.size
        guard size.width > 0, size.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: visible.midX / size.width, y: visible.midY / size.height)
    }

    var visibleFraction: CGRect {
        let size = canvas.frame.size
        guard size.width > 0, size.height > 0 else { return ZoomNavigatorModel.unit }
        let visible = contentView.bounds
        return CGRect(x: visible.minX / size.width, y: visible.minY / size.height, width: visible.width / size.width, height: visible.height / size.height)
            .intersection(ZoomNavigatorModel.unit)
    }

    var margins: PictureMargins {
        let picture = convert(canvas.bounds, from: canvas)
        return PictureMargins(
            left: max(0, picture.minX),
            right: max(0, bounds.width - picture.maxX),
            top: max(0, isFlipped ? picture.minY : bounds.height - picture.maxY)
        )
    }

    var shownImage: CGImage? {
        if let animationFrame { return animationFrame }
        guard let screen else { return nil }
        guard let detail, !fitIsCovered, needsMoreThan(screen.image, showing: pictureSize.width) else { return screen.image }
        return detail
    }

    func show(_ decoded: DecodedImage, request: ImageRequest, scale: CGFloat, options: ZoomOptions, orientation: Orientation = Orientation(), partner: SidePartner? = nil) {
        let newPartnerImage = partner?.decoded.image !== self.partner?.decoded.image
        guard request != shown || decoded.image !== screen?.image || scale != self.scale || options != self.options || orientation != self.orientation || partner?.request != self.partner?.request || newPartnerImage else { return }
        muted = true
        defer { muted = false }
        let first = shown == nil
        let renamed = request.page == shown?.page && decoded.image === screen?.image
        let fresh = !first && !Self.same(request, shown) && !renamed
        let swapped = !Self.same(partner?.request, self.partner?.request)
        canvas.setAccessibilityLabel(partner.map { SidePair.names(request.url.lastPathComponent, $0.request.url.lastPathComponent) } ?? request.url.lastPathComponent)
        if !first, request == shown, scale == self.scale, options == self.options, decoded.image !== screen?.image, screen?.isComplete == true {
            detail = nil
            canvas.tiles = nil
            animationFrame = nil
            reloads += 1
        }
        if newPartnerImage, !swapped, partner?.request == self.partner?.request, self.partner?.decoded.isComplete == true {
            partnerDetail = nil
            canvas.partnerTiles = nil
            reloads += 1
        }
        if !first, !fresh, !swapped, scale == self.scale, options == self.options, orientation == self.orientation, decoded.pointSize == screen?.pointSize, partner?.decoded.pointSize == self.partner?.decoded.pointSize {
            shown = request
            screen = decoded
            self.partner = partner
            return refreshContents()
        }
        let wasFitted = targetIsFitted
        let modeChanged = options.fit != self.options.fit
        let ratio = first ? 1 : zoomTarget / fit
        let carried = fresh ? centre : self.orientation.carrying(centre, to: orientation)
        let flipping = !first && !fresh && decoded.image === screen?.image && orientation.turns == self.orientation.turns && orientation.flipped != self.orientation.flipped
        self.scale = scale
        self.options = options
        self.orientation = orientation
        if first || fresh {
            detail = nil
            canvas.tiles = nil
            animationFrame = nil
        }
        if fresh {
            if fadeTarget == request.url, !reducesMotion() { canvas.layer?.add(Self.fade, forKey: "slideshowFade") }
            fadeTarget = nil
        }
        if swapped {
            partnerDetail = nil
            canvas.partnerTiles = nil
        }
        shown = request
        screen = decoded
        self.partner = partner
        if partner == nil {
            canvas.partnerFace = nil
        } else if canvas.partnerFace == nil {
            canvas.partnerFace = PictureFace()
        }
        let whole = pair?.size ?? decoded.pointSize
        canvas.setFrameSize(orientation.swapsSides ? CGSize(width: whole.height, height: whole.width) : whole)
        layOutFace(animatingFrom: settling ?? (flipping ? canvas.face.transform : nil))
        settling = nil
        fitTiles()
        let resets = first || swapped || modeChanged || (fresh && options.resetsOnPictureChange)
        let zoom = resets || wasFitted ? fit : fresh ? ratio * fit : zoomTarget
        place(zoom, around: resets ? CGPoint(x: 0.5, y: 0.5) : carried)
        if resets || wasFitted { startAtEdge() }
    }

    private func startAtEdge() {
        switch options.fit {
        case .window: break
        case .width: _ = scrollToEnd(bottom: false)
        case .height:
            var rect = contentView.bounds
            rect.origin.x = 0
            reveal(rect)
        case .fill: pan(toCentre: CGPoint(x: 0.5, y: 0.5))
        }
    }

    func adopt(_ image: CGImage, for request: ImageRequest) {
        if Self.same(request, partner?.request) { return holdPartner(image) }
        guard !rendered, Self.same(request, shown) else { return }
        hold(image)
    }

    private func holdPartner(_ image: CGImage) {
        guard image !== partnerDetail else { return }
        partnerDetail = image
        canvas.partnerTiles = PictureTiles(image: image)
        fitTiles()
        refreshContents()
    }

    func adoptRender(_ image: CGImage) {
        if rendered { hold(image) }
    }

    private func hold(_ image: CGImage) {
        guard image !== detail else { return }
        detail = image
        canvas.tiles = PictureTiles(image: image)
        fitTiles()
        refreshContents()
    }

    func showFrame(_ image: CGImage, for request: ImageRequest) {
        guard Self.same(request, shown), image !== animationFrame else { return }
        animationFrame = image
        LiveTextOverlay.attached(to: self)?.refreshAnalysis()
        refreshContents()
    }

    func zoom(to target: CGFloat, at point: CGPoint? = nil) {
        guard shown != nil, !isLive else { return }
        let size = canvas.frame.size
        let fraction = point.map { CGPoint(x: $0.x / size.width, y: $0.y / size.height) } ?? centre
        if options.animates, point == nil, !reducesMotion() {
            glide(to: clamped(target), holding: CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY), settling: fraction)
        } else {
            place(target, around: fraction)
        }
    }

    func step(zoomingIn: Bool) {
        zoom(to: ZoomMath.stepped(zoomTarget, zoomingIn: zoomingIn, fit: fit, percent: CGFloat(options.step)))
    }

    func zoom(to target: CGFloat, holding point: CGPoint) {
        guard shown != nil, !isLive else { return }
        let zoom = clamped(target)
        let visible = contentView.bounds
        let ratio = magnification / zoom
        let size = canvas.frame.size
        let x = point.x - (point.x - visible.minX) * ratio + visible.width * ratio / 2
        let y = point.y - (point.y - visible.minY) * ratio + visible.height * ratio / 2
        let fraction = CGPoint(x: x / size.width, y: y / size.height)
        if options.animates, !reducesMotion() { glide(to: zoom, holding: point, settling: fraction) } else { place(zoom, around: fraction) }
        changed()
    }

    private func glide(to zoom: CGFloat, holding point: CGPoint, settling fraction: CGPoint, instant: Bool = false) {
        guard gliding != zoom else { return }
        limit()
        gliding = zoom
        glides += 1
        let id = glides
        NSAnimationContext.runAnimationGroup { context in
            context.duration = instant ? 0 : Self.glideTime
            animator().setMagnification(zoom, centeredAt: point)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.glides == id else { return }
                self.gliding = nil
                self.place(zoom, around: fraction)
                self.changed()
            }
        }
    }

    private func stopGlide() {
        guard gliding != nil else { return }
        gliding = nil
        glides += 1
        let zoom = magnification
        let point = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().setMagnification(zoom, centeredAt: point)
        }
    }

    var wantedDetail: ImageRequest? {
        guard !rendered, animationFrame == nil, let shown, let screen else { return nil }
        return wanted(shown, screen, held: detail, size: pictureSize)
    }

    var wantedPartnerDetail: ImageRequest? {
        guard let partner, let pair else { return nil }
        return wanted(partner.request, partner.decoded, held: partnerDetail, size: pair.second)
    }

    private func wanted(_ request: ImageRequest, _ screen: DecodedImage, held detail: CGImage?, size: CGSize) -> ImageRequest? {
        guard screen.isComplete, !fitIsCovered, needsMoreThan(screen.image, showing: size.width) else { return nil }
        guard screen.isVector else {
            guard detail == nil else { return nil }
            return ImageRequest(url: request.url, page: request.page, colorSpace: request.colorSpace)
        }
        guard !isLive else { return nil }
        let wide = size.width * magnification * scale
        let tall = size.height * magnification * scale
        let cap = min(1, Self.vectorSide / max(wide, tall))
        let box = CGSize(width: (wide * cap).rounded(.up), height: (tall * cap).rounded(.up))
        let held = [screen.image, detail].compactMap { $0 }.map { CGFloat($0.width * $0.height) }.max() ?? 0
        guard held < 0.8 * box.width * box.height else { return nil }
        return ImageRequest(url: request.url, page: request.page, fitting: box, colorSpace: request.colorSpace, dynamicRange: request.dynamicRange)
    }

    func smartRect(at point: NSPoint) -> NSRect {
        let visible = contentView.bounds
        let target = ZoomMath.smart(magnification, fit: fit)
        let window = contentView.frame.size
        let size = CGSize(width: window.width / target, height: window.height / target)
        guard target != fit else {
            let whole = canvas.bounds
            return NSRect(x: whole.midX - size.width / 2, y: whole.midY - size.height / 2, width: size.width, height: size.height)
        }
        let x = point.x - (point.x - visible.minX) * size.width / visible.width
        let y = point.y - (point.y - visible.minY) * size.height / visible.height
        return NSRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size)
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard shown != nil else { return super.setFrameSize(newSize) }
        let wasFitted = targetIsFitted
        let carried = centre
        super.setFrameSize(newSize)
        tile()
        place(wasFitted ? fit : zoomTarget, around: carried)
    }

    private func limit() {
        let bounds = ZoomMath.bounds(fit: fit, noZoomBelowFit: options.noZoomBelowFit)
        maxMagnification = bounds.upperBound
        minMagnification = bounds.lowerBound
    }

    private func place(_ zoom: CGFloat, around fraction: CGPoint) {
        let interrupts = gliding != nil
        gliding = nil
        limit()
        magnification = clamped(zoom)
        pan(toCentre: fraction)
        refreshContents()
        if interrupts {
            glide(to: magnification, holding: CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY), settling: fraction, instant: true)
        }
    }

    func pan(toCentre fraction: CGPoint) {
        let size = canvas.frame.size
        let visible = contentView.bounds.size
        let wanted = NSRect(x: fraction.x * size.width - visible.width / 2, y: fraction.y * size.height - visible.height / 2, width: visible.width, height: visible.height)
        contentView.scroll(to: contentView.constrainBoundsRect(wanted).origin)
        reflectScrolledClipView(contentView)
    }

    private func clamped(_ zoom: CGFloat) -> CGFloat {
        let bounds = ZoomMath.bounds(fit: fit, noZoomBelowFit: options.noZoomBelowFit)
        return min(max(zoom, bounds.lowerBound), bounds.upperBound)
    }

    private func paint(_ layer: CALayer, _ showing: CGImage?, under tiles: PictureTiles?) {
        let covered = tiles.map { !$0.isHidden && !Self.isSolid($0.image) } ?? false
        let contents = covered ? nil : showing
        guard layer.contents as AnyObject? !== contents else { return }
        layer.contents = contents
        let float = showing?.bitmapInfo.contains(.floatComponents) == true
        let space = showing?.colorSpace
        Availability.showsExtendedRange(layer, space.map { CGColorSpaceUsesITUR_2100TF($0) || float && CGColorSpaceUsesExtendedRange($0) } ?? false)
    }

    private func sharpen(_ layer: CALayer?, _ image: CGImage?, of decoded: DecodedImage?, across width: CGFloat) {
        guard let layer, let image, let decoded else { return }
        let dots = width * magnification * scale / CGFloat(image.width)
        let ownPixels = decoded.isComplete && !decoded.isVector && CGFloat(image.width) >= decoded.pixelSize.width
        let wanted: CALayerContentsFilter = options.sharpPixels || ownPixels && dots >= Self.sharpDots ? .nearest : .linear
        if layer.magnificationFilter != wanted { layer.magnificationFilter = wanted }
    }

    private func refreshContents() {
        let image = shownImage
        if image !== drawn {
            drawn = image
            canvas.tiles?.isHidden = image !== canvas.tiles?.image
        }
        let facing = animationFrame ?? screen?.image
        paint(canvas.face, facing, under: canvas.tiles)
        sharpen(canvas.face, facing, of: screen, across: pictureSize.width)
        sharpen(canvas.tiles, canvas.tiles?.image, of: screen, across: pictureSize.width)
        if let partner, let pair, let face = canvas.partnerFace {
            canvas.partnerTiles?.isHidden = fitIsCovered || !needsMoreThan(partner.decoded.image, showing: pair.second.width)
            paint(face, partner.decoded.image, under: canvas.partnerTiles)
            sharpen(face, partner.decoded.image, of: partner.decoded, across: pair.second.width)
            sharpen(canvas.partnerTiles, canvas.partnerTiles?.image, of: partner.decoded, across: pair.second.width)
        }
    }

    private func fitTiles() {
        lay(canvas.tiles, over: canvas.face)
        lay(canvas.partnerTiles, over: canvas.partnerFace)
    }

    private func lay(_ tiles: PictureTiles?, over face: PictureFace?) {
        guard let tiles, let face, face.bounds.width > 0 else { return }
        tiles.frame = face.bounds
        tiles.contentsScale = CGFloat(tiles.image.width) / face.bounds.width
    }

    func attach(clip: ClipLayer?) {
        canvas.clip = clip
        clip?.frame = canvas.face.bounds
    }

    private func layOutFace(animatingFrom old: CATransform3D? = nil) {
        let face = canvas.face
        let size = pictureSize
        face.bounds = CGRect(origin: .zero, size: size)
        canvas.clip?.frame = face.bounds
        face.anchorPoint = CGPoint(x: pair.map { $0.size.width / max(size.width, 1) / 2 } ?? 0.5, y: 0.5)
        face.position = CGPoint(x: canvas.frame.width / 2, y: canvas.frame.height / 2)
        face.contentsScale = scale
        if let pair, let second = canvas.partnerFace {
            second.frame = CGRect(origin: CGPoint(x: pair.first.width, y: 0), size: pair.second)
            second.contentsScale = scale
        }
        twisted = 0
        set(orientation.transform, animatingFrom: old)
    }

    private func set(_ next: CATransform3D, animatingFrom old: CATransform3D?) {
        let face = canvas.face
        face.transform = next
        guard let old, !reducesMotion(), !CATransform3DEqualToTransform(old, next) else { return }
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = NSValue(caTransform3D: old)
        move.toValue = NSValue(caTransform3D: next)
        move.duration = Self.turnTime
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        face.add(move, forKey: "turn")
    }

    func twist(by degrees: Double) {
        guard shown != nil, rotates else { return }
        twisted += degrees
        canvas.face.removeAnimation(forKey: "turn")
        canvas.face.transform = CATransform3DConcat(orientation.transform, CATransform3DMakeRotation(CGFloat(twisted * .pi / 180), 0, 0, 1))
    }

    func settleTwist() {
        guard shown != nil, twisted != 0 else { return }
        let quarters = Orientation.quarters(forClockwiseDegrees: twisted)
        let live = canvas.face.transform
        twisted = 0
        if quarters % 4 == 0 {
            set(orientation.transform, animatingFrom: live)
        } else {
            settling = live
            turnPicture(quarters)
        }
    }

    private func needsMoreThan(_ image: CGImage, showing width: CGFloat) -> Bool {
        (width * magnification * scale).rounded(.down) > CGFloat(image.width)
    }

    @objc private func moved(_ notification: Notification) {
        refreshContents()
        window?.invalidateCursorRects(for: canvas)
        if !muted { changed() }
    }

    @objc private func pinchBegan(_ notification: Notification) {
        isLive = true
        stopGlide()
        settleTwist()
    }

    @objc private func pinchEnded(_ notification: Notification) {
        isLive = false
        let landed = ZoomMath.landed(magnification, fit: fit)
        if landed != magnification { place(landed, around: centre) }
        changed()
    }

    private static func same(_ one: ImageRequest?, _ other: ImageRequest?) -> Bool {
        one?.url == other?.url && one?.page == other?.page
    }
}

final class CentringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView?.frame, rect.width > 0, rect.height > 0 else { return rect }
        if rect.width > document.width { rect.origin.x = document.midX - rect.width / 2 }
        if rect.height > document.height { rect.origin.y = document.midY - rect.height / 2 }
        let pixels = frame.width / rect.width * ((superview as? PictureScroller)?.scale ?? 1)
        rect.origin.x = Self.onPixel(rect.origin.x, pixels)
        rect.origin.y = Self.onPixel(rect.origin.y, pixels)
        return rect
    }

    nonisolated static func onPixel(_ value: CGFloat, _ pixels: CGFloat) -> CGFloat {
        ((value * pixels * 1024).rounded() / 1024).rounded() / pixels
    }
}

nonisolated final class PictureFace: CALayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

final class PictureCanvas: NSView {
    let face = PictureFace()
    var tiles: PictureTiles? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let tiles { face.insertSublayer(tiles, at: 0) }
        }
    }
    var clip: ClipLayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let clip { face.addSublayer(clip) }
        }
    }
    var partnerFace: PictureFace? {
        didSet {
            oldValue?.removeFromSuperlayer()
            guard let partnerFace else { return }
            partnerFace.contentsGravity = .resize
            face.addSublayer(partnerFace)
        }
    }
    var partnerTiles: PictureTiles? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let partnerTiles { partnerFace?.insertSublayer(partnerTiles, at: 0) }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        face.contentsGravity = .resize
        layer?.addSublayer(face)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {}

    override func rectForSmartMagnification(at location: NSPoint, in visibleRect: NSRect) -> NSRect {
        (enclosingScrollView as? PictureScroller)?.smartRect(at: location) ?? .zero
    }
}
