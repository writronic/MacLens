import AppKit
import Combine
import Foundation

enum DockTileGeometry {
    static let edge: CGFloat = 128
    static let capsule = CGRect(x: 18, y: 92, width: 92, height: 16)
    static let barSize = CGSize(width: 80, height: 20)
    static let shadowBlur: CGFloat = 2
    static let outline: CGFloat = 0.5

    static var cornerRadius: CGFloat { capsule.height / 2 }

    static var bar: CGRect {
        CGRect(
            x: capsule.midX - barSize.width / 2, y: capsule.midY - barSize.height / 2,
            width: barSize.width, height: barSize.height
        )
    }
}

final class DockTileView: NSView {
    let bar = NSProgressIndicator()

    private static let backing = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0x32 / 255, green: 0x32 / 255, blue: 0x32 / 255, alpha: 1) : .white
    }

    private static let outline = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .clear : NSColor.black.withAlphaComponent(0.15)
    }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: CGRect(origin: .zero, size: CGSize(width: DockTileGeometry.edge, height: DockTileGeometry.edge)))
        bar.style = .bar
        bar.controlSize = .regular
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.frame = DockTileGeometry.bar
        addSubview(bar)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var fraction: Double {
        get { bar.doubleValue }
        set { bar.doubleValue = min(max(newValue, 0), 1) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSApp.applicationIconImage.draw(in: bounds)
            let capsule = NSBezierPath(
                roundedRect: DockTileGeometry.capsule, xRadius: DockTileGeometry.cornerRadius, yRadius: DockTileGeometry.cornerRadius
            )
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
            shadow.shadowOffset = CGSize(width: 0, height: -1)
            shadow.shadowBlurRadius = DockTileGeometry.shadowBlur
            shadow.set()
            Self.backing.setFill()
            capsule.fill()
            NSGraphicsContext.restoreGraphicsState()
            let inset = DockTileGeometry.outline / 2
            let line = NSBezierPath(
                roundedRect: DockTileGeometry.capsule.insetBy(dx: inset, dy: inset),
                xRadius: DockTileGeometry.cornerRadius - inset, yRadius: DockTileGeometry.cornerRadius - inset
            )
            line.lineWidth = DockTileGeometry.outline
            Self.outline.setStroke()
            line.stroke()
        }
    }
}

final class DockProgress {
    struct Tile {
        var show: (NSView?) -> Void
        var display: () -> Void
    }

    private struct Snapshot: Equatable {
        let state: BatchModel.State
        let completed: Int
        let total: Int
    }

    private let defaults: UserDefaults
    private let tile: Tile
    private let view = DockTileView()
    private var shown = false
    private var subscription: AnyCancellable?

    init(model: BatchModel, defaults: UserDefaults, tile: Tile) {
        self.defaults = defaults
        self.tile = tile
        subscription = Publishers.CombineLatest3(model.$state, model.$completed, model.$total)
            .map { Snapshot(state: $0, completed: $1, total: $2) }
            .removeDuplicates()
            .sink { [weak self] in self?.update($0) }
    }

    private func update(_ snapshot: Snapshot) {
        guard snapshot.state == .running, BatchOptions.showsProgressInDock.read(defaults) else {
            if shown {
                shown = false
                tile.show(nil)
                tile.display()
            }
            return
        }
        view.fraction = snapshot.total > 0 ? Double(snapshot.completed) / Double(snapshot.total) : 0
        if !shown {
            shown = true
            tile.show(view)
        }
        tile.display()
    }
}
