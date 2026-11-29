import AppKit
import SwiftUI

struct EngineSurface: NSViewRepresentable {
    final class Surface: NSView {}

    let view: NSView

    static func makeView() -> NSView {
        let view = Surface()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        return view
    }

    func makeNSView(context: Context) -> NSView { view }

    func updateNSView(_ view: NSView, context: Context) {}
}
