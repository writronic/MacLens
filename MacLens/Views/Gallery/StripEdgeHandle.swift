import AppKit
import Foundation
import SwiftUI

struct StripEdgeHandle: NSViewRepresentable {
    static let thickness: CGFloat = 6

    let edge: GalleryOptions.Edge
    let defaults: UserDefaults

    func makeNSView(context: Context) -> Grip { Grip() }

    func updateNSView(_ view: Grip, context: Context) {
        view.edge = edge
        view.defaults = defaults
    }

    static func side(from start: Double, moved: CGFloat, edge: GalleryOptions.Edge) -> Double {
        let sizes = GalleryOptions.stripItemSizes
        return min(max(start + Double(edge == .top ? -moved : moved), sizes.lowerBound), sizes.upperBound).rounded()
    }

    final class Grip: NSView {
        var edge = GalleryOptions.Edge.bottom
        var defaults = UserDefaults.standard
        let cursor = NSCursor.resizeUpDown
        private var pressed: (y: CGFloat, side: Double)?
        private var written = 0.0

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: cursor)
        }

        override func mouseDown(with event: NSEvent) {
            let side = GalleryOptions.stripItemSize.read(defaults).rounded()
            pressed = (event.locationInWindow.y, side)
            written = side
        }

        override func mouseDragged(with event: NSEvent) {
            guard let pressed else { return }
            let side = StripEdgeHandle.side(from: pressed.side, moved: event.locationInWindow.y - pressed.y, edge: edge)
            guard side != written else { return }
            written = side
            defaults.set(side, forKey: GalleryOptions.stripItemSize.key)
        }

        override func mouseUp(with event: NSEvent) {
            pressed = nil
            window?.invalidateCursorRects(for: self)
        }
    }
}
