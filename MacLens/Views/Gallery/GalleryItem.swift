import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import QuartzCore

final class GalleryItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GalleryItem")
    let tile = GalleryTile()

    override func loadView() {
        view = tile
    }
}

final class GalleryTilePart: NSImageView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class GalleryTile: NSView, NSViewToolTipOwner {
    struct Look: Equatable {
        var image: CGImage?
        var facts: FileFacts?
        var failure: MacLensError?
        var motion = false
        var video = false
        var shape = GalleryOptions.Shape.fill
        var side: CGFloat = GalleryOptions.stripItemSize.fallback
        var place: String?
        var modified: Date?
        var labelled = false

        var tags: [Int] { Array((facts?.tagColors ?? []).filter { (1...7).contains($0) }.prefix(3)) }
    }

    private(set) var url: URL?
    private(set) var look = Look()
    var isShown = false {
        didSet { if isShown != oldValue { shownChanged() } }
    }
    var isMenuTarget = false {
        didSet { if isMenuTarget != oldValue { ringsChanged() } }
    }
    var windowIsKey = true {
        didSet { if windowIsKey != oldValue { needsDisplay = true } }
    }
    var differentiates = NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor {
        didSet { if differentiates != oldValue { ringsChanged() } }
    }
    var labelColors: [NSColor] = []
    var timeZone = TimeZone.current
    var locale = Locale.current

    let fill = CALayer()
    let picture = CALayer()
    let ring = CALayer()
    let menuRing = CALayer()
    let outline = CALayer()
    private(set) var dots: [CALayer] = []
    let warning = GalleryTilePart()
    let badge = CALayer()
    let glyph = GalleryTilePart()
    let name = NSTextField(labelWithString: "")
    private var tip: NSView.ToolTipTag?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for part in [fill, picture, ring, menuRing, outline, badge] { layer?.addSublayer(part) }
        fill.cornerRadius = 8
        fill.isHidden = true
        picture.cornerRadius = 4
        picture.masksToBounds = true
        ring.borderWidth = 3
        ring.cornerRadius = 9
        ring.isHidden = true
        menuRing.borderWidth = 2
        menuRing.cornerRadius = 8
        menuRing.isHidden = true
        outline.borderWidth = 2
        outline.cornerRadius = 10
        outline.isHidden = true
        warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        warning.contentTintColor = .secondaryLabelColor
        warning.imageScaling = .scaleNone
        warning.isHidden = true
        warning.setAccessibilityElement(false)
        addSubview(warning)
        badge.backgroundColor = CGColor(gray: 0, alpha: 0.45)
        badge.isHidden = true
        glyph.image = NSImage(systemSymbolName: "livephoto", accessibilityDescription: nil)
        glyph.contentTintColor = .white
        glyph.imageScaling = .scaleNone
        glyph.isHidden = true
        glyph.setAccessibilityElement(false)
        addSubview(glyph)
        name.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        name.alignment = .center
        name.lineBreakMode = .byTruncatingMiddle
        name.usesSingleLineMode = true
        name.isHidden = true
        name.setAccessibilityElement(false)
        addSubview(name)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NSWorkspace.shared.notificationCenter
        center.removeObserver(self, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        guard window != nil else { return }
        center.addObserver(self, selector: #selector(displayOptionsChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        displayOptionsChanged()
    }

    @objc private func displayOptionsChanged() {
        differentiates = NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
    }

    func show(_ url: URL, _ look: Look) {
        let named = url != self.url
        self.url = url
        guard look != self.look || named else { return }
        if named || look.motion != self.look.motion || look.video != self.look.video {
            setAccessibilityLabel(Self.spoken(url, motion: look.motion, video: look.video))
        }
        let tagsChanged = look.tags != self.look.tags
        let symbolChanged = look.video != self.look.video
        let labelChanged = look.labelled != self.look.labelled
        self.look = look
        Self.quietly {
            picture.contents = look.image
            picture.contentsGravity = Self.gravity(of: look.shape)
            warning.isHidden = look.failure == nil
            badge.isHidden = !(look.motion || look.video)
            glyph.isHidden = badge.isHidden
            if symbolChanged {
                glyph.image = NSImage(systemSymbolName: look.video ? "play.fill" : "livephoto", accessibilityDescription: nil)
            }
            if tagsChanged { rebuildDots() }
            if named { name.stringValue = url.lastPathComponent }
            name.isHidden = !look.labelled
        }
        if labelChanged { ringsChanged() }
        needsDisplay = true
        needsLayout = true
    }

    static func spoken(_ url: URL, motion: Bool, video: Bool = false) -> String {
        if video { return "\(url.lastPathComponent), \(String(localized: "Video", table: "Gallery"))" }
        return motion ? "\(url.lastPathComponent), \(String(localized: "Motion Photo", table: "Gallery"))" : url.lastPathComponent
    }

    static func gravity(of shape: GalleryOptions.Shape) -> CALayerContentsGravity {
        switch shape {
        case .fit, .square: .resizeAspect
        case .fill, .squareFill: .resizeAspectFill
        }
    }

    override func updateLayer() {
        Self.quietly {
            picture.backgroundColor = look.image == nil ? NSColor.quaternaryLabelColor.cgColor : nil
            ring.borderColor = (windowIsKey ? NSColor.controlAccentColor : NSColor.systemGray).cgColor
            menuRing.borderColor = NSColor.controlAccentColor.cgColor
            outline.borderColor = NSColor.labelColor.cgColor
            fill.backgroundColor = Self.fillColor(windowIsKey: windowIsKey).cgColor
            for (dot, tag) in zip(dots, look.tags) {
                dot.backgroundColor = labelColors.indices.contains(tag) ? labelColors[tag].cgColor : nil
                dot.borderColor = NSColor.white.cgColor
            }
        }
        name.textColor = Self.nameColor(shown: isShown, windowIsKey: windowIsKey)
    }

    static func fillColor(windowIsKey: Bool) -> NSColor {
        windowIsKey ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor
    }

    static func nameColor(shown: Bool, windowIsKey: Bool) -> NSColor {
        shown && windowIsKey ? .alternateSelectedControlTextColor : .labelColor
    }

    static func pictureFrame(in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX + inset, y: bounds.minY + nameBand, width: bounds.width - 2 * inset, height: bounds.height - nameBand - inset)
    }

    static let inset: CGFloat = 6
    static let nameBand: CGFloat = 19

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        let area = look.labelled ? Self.pictureFrame(in: bounds) : bounds
        Self.quietly {
            fill.frame = bounds
            picture.frame = area
            ring.frame = area.insetBy(dx: -5, dy: -5)
            menuRing.frame = look.labelled ? bounds : bounds.insetBy(dx: -4, dy: -4)
            outline.frame = bounds.insetBy(dx: -2, dy: -2)
            let diameter = Self.grown(8, by: 2, at: look.side)
            let inset = Self.grown(5, by: 3, at: look.side)
            let step = Self.aligned(diameter * 0.6, scale)
            for (offset, dot) in dots.enumerated() {
                let behind = CGFloat(dots.count - 1 - offset)
                let x = area.maxX - inset - diameter - behind * step
                dot.frame = CGRect(x: x - 1, y: area.minY + inset - 1, width: diameter + 2, height: diameter + 2)
                dot.cornerRadius = diameter / 2 + 1
            }
        }
        let disc = Self.grown(18, by: 6, at: look.side)
        let glyphSide = Self.grown(16, by: 4, at: look.side)
        let corner = Self.grown(5, by: 3, at: look.side)
        Self.quietly {
            let edge = look.video ? area.minY + corner : area.maxY - corner - disc
            badge.frame = CGRect(x: Self.aligned(area.minX + corner, scale), y: Self.aligned(edge, scale), width: disc, height: disc)
            badge.cornerRadius = disc / 2
        }
        let playSide = Self.grown(10, by: 3, at: look.side)
        glyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: look.video ? playSide : (glyphSide * 0.75).rounded(), weight: .regular)
        glyph.frame = CGRect(
            x: Self.aligned(badge.frame.midX - glyphSide / 2 + (look.video ? 0.5 : 0), scale), y: Self.aligned(badge.frame.midY - glyphSide / 2, scale),
            width: glyphSide, height: glyphSide
        )
        let side = Self.grown(24, by: 16, at: look.side)
        warning.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: (side * 0.75).rounded(), weight: .regular)
        warning.frame = CGRect(
            x: Self.aligned(area.midX - side / 2, scale), y: Self.aligned(area.midY - side / 2, scale), width: side, height: side
        )
        let nameHeight = name.fittingSize.height.rounded(.up)
        name.frame = CGRect(
            x: bounds.minX + Self.inset, y: Self.aligned(bounds.minY + (Self.nameBand - nameHeight) / 2, scale),
            width: max(bounds.width - 2 * Self.inset, 0), height: nameHeight
        )
        if let tip { removeToolTip(tip) }
        tip = addToolTip(bounds, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let url else { return "" }
        return Self.helpText(for: url, facts: look.facts, failure: look.failure, timeZone: timeZone, locale: locale, place: look.place, modified: look.modified)
    }

    static func helpText(for url: URL, facts: FileFacts?, failure: MacLensError?, timeZone: TimeZone = .current, locale: Locale = .current, place: String? = nil, modified: Date? = nil) -> String {
        let name = url.lastPathComponent
        if let failure {
            return [String(localized: "MacLens can’t open “\(name)”."), failure.reason(folder: false)].joined(separator: "\n")
        }
        var lines = [name, place ?? url.deletingLastPathComponent().lastPathComponent]
        guard let facts else { return lines.joined(separator: "\n") }
        let size = facts.byteCount.formatted(.byteCount(style: .file).locale(locale))
        lines.append(String(format: String(localized: "Size: %@", table: "Gallery"), locale: locale, size))
        if let pixels = facts.pixelSize {
            let format = String(localized: "Dimensions: %1$lld × %2$lld", table: "Gallery")
            lines.append(String(format: format, Int64(pixels.width.rounded()), Int64(pixels.height.rounded())))
        }
        if let date = place == nil ? facts.modified : modified {
            let text = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
            lines.append(String(format: String(localized: "Modified: %@", table: "Gallery"), locale: locale, text))
        }
        return lines.joined(separator: "\n")
    }

    private func shownChanged() {
        ringsChanged()
        setAccessibilitySelected(isShown)
    }

    private func ringsChanged() {
        Self.quietly {
            ring.isHidden = !isShown || look.labelled
            menuRing.isHidden = !isMenuTarget || isShown
            fill.isHidden = !isShown || !look.labelled
            outline.isHidden = !isShown || !look.labelled || !differentiates
        }
        needsDisplay = true
    }

    private func rebuildDots() {
        dots.forEach { $0.removeFromSuperlayer() }
        dots = look.tags.map { _ in
            let dot = CALayer()
            dot.borderWidth = 1
            return dot
        }
        dots.forEach { layer?.addSublayer($0) }
    }

    static func grown(_ base: CGFloat, by span: CGFloat, at side: CGFloat) -> CGFloat {
        (base + span * min(max((side - 76) / 74, 0), 1)).rounded()
    }

    private static func aligned(_ value: CGFloat, _ scale: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }

    private static func quietly(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
