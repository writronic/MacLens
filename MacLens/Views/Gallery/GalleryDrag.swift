import AppKit
import Foundation

final class GalleryDrag: NSObject, NSDraggingSource {
    static let threshold: CGFloat = 4

    static func item(for file: URL, thumbnail: CGImage?, frame: NSRect) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let image = thumbnail.map { NSImage(cgImage: $0, size: frame.size) }
            ?? NSImage(size: frame.size, flipped: false) { rect in
                NSColor.quaternaryLabelColor.setFill()
                rect.fill()
                return true
            }
        item.setDraggingFrame(frame, contents: image)
        return item
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
