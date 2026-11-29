import AppKit
import SwiftUI

final class AboutWindow: NSWindowController {
    enum Metrics {
        static let side: CGFloat = 32
        static let minWidth: CGFloat = 360
    }

    private var placed = false

    init(open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        let host = NSHostingController(
            rootView: AboutWindow.pane(open: open)
                .padding(.horizontal, Metrics.side).padding(.bottom, AboutPane.Metrics.top).frame(minWidth: Metrics.minWidth)
        )
        host.sizingOptions = []
        let window = EscapeClosingWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = String(localized: "About MacLens", table: "Settings")
        window.identifier = NSUserInterfaceItemIdentifier("about")
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        fit()
    }

    private static func pane(open: @escaping (URL) -> Void) -> some View {
        AboutPane(open: open).fixedSize()
    }

    private func measure() -> CGSize {
        let pane = NSHostingController(rootView: Self.pane(open: { _ in })).sizeThatFits(in: .zero)
        return CGSize(width: max(Metrics.minWidth, pane.width + 2 * Metrics.side), height: pane.height + AboutPane.Metrics.top)
    }

    private func fit() {
        guard let window else { return }
        let fit = measure()
        let scale = window.backingScaleFactor
        let content = NSSize(width: (fit.width * scale).rounded(.up) / scale, height: (fit.height * scale).rounded(.up) / scale)
        let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
        let frame = window.frame
        window.setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        if !placed, let window {
            window.center()
            placed = true
        }
        showWindow(nil)
    }
}
