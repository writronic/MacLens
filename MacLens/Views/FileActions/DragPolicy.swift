import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

enum DragPolicy {
    static let iconSide: CGFloat = 64
    static let source = GalleryDrag()

    static func startsFileDrag(canPan: Bool, hasFile: Bool, moved: CGFloat) -> Bool {
        !canPan && hasFile && moved > GalleryDrag.threshold
    }

    static func startFileDrag(on scroller: PictureScroller, after event: NSEvent, begin: @MainActor (URL, NSEvent, NSView) -> Void = begin) -> Bool {
        guard let press = scroller.dragPress else { return false }
        let moved = hypot(event.locationInWindow.x - press.locationInWindow.x, event.locationInWindow.y - press.locationInWindow.y)
        guard startsFileDrag(canPan: scroller.canPan, hasFile: scroller.shown != nil, moved: moved), let file = scroller.shown?.url else { return false }
        scroller.dragPress = nil
        scroller.pointer.cancel()
        begin(file, press, scroller)
        return true
    }

    static func begin(_ file: URL, _ press: NSEvent, on view: NSView) {
        guard view.window != nil else { return }
        let item = item(for: file, at: view.convert(press.locationInWindow, from: nil))
        view.beginDraggingSession(with: [item], event: press, source: source)
    }

    static func item(for file: URL, at point: NSPoint) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let frame = NSRect(x: point.x - iconSide / 2, y: point.y - iconSide / 2, width: iconSide, height: iconSide)
        item.setDraggingFrame(frame, contents: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data))
        return item
    }
}
