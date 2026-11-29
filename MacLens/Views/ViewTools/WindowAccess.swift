import AppKit
import SwiftUI

struct WindowAccess: NSViewRepresentable {
    let attach: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> AccessView {
        let view = AccessView()
        view.attach = attach
        return view
    }

    func updateNSView(_ view: AccessView, context: Context) { view.attach = attach }

    final class AccessView: NSView {
        var attach: @MainActor (NSWindow) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { attach(window) }
        }
    }
}

extension NSWindow {
    func allowFullScreen() {
        collectionBehavior.formUnion([.fullScreenPrimary, .fullScreenAllowsTiling])
    }
}
