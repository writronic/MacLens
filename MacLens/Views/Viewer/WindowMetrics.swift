import AppKit
import CoreGraphics
import Foundation
import MacLensInterface
import SwiftUI

struct WindowMetrics: NSViewRepresentable {
    struct Reading: Equatable {
        let box: CGSize
        let colorSpace: CGColorSpace?
        var dynamicRange: ImageDynamicRange = .standard
    }

    let report: @MainActor (Reading) -> Void

    static func reading(of screen: NSScreen?) -> Reading? {
        guard let screen else { return nil }
        let size = screen.visibleFrame.size
        let scale = screen.backingScaleFactor
        return Reading(box: CGSize(width: (size.width * scale).rounded(.up), height: (size.height * scale).rounded(.up)), colorSpace: screen.colorSpace?.cgColorSpace, dynamicRange: dynamicRange(headroom: screen.maximumPotentialExtendedDynamicRangeColorComponentValue))
    }

    static func dynamicRange(headroom: CGFloat) -> ImageDynamicRange {
        Availability.decodesHighDynamicRange && headroom > 1 ? .high : .standard
    }

    func makeNSView(context: Context) -> MetricsView { MetricsView() }

    func updateNSView(_ view: MetricsView, context: Context) { view.report = report }

    class MetricsView: NSView {
        static let settle = Duration.milliseconds(250)
        var report: @MainActor (Reading) -> Void = { _ in }
        private(set) var settling: Task<Void, Never>?
        private var reported = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window else { return }
            for name in [NSWindow.didChangeBackingPropertiesNotification, NSWindow.didChangeScreenNotification, NSWindow.didChangeScreenProfileNotification] {
                center.addObserver(self, selector: #selector(changed(_:)), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(changed(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
            measure()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            guard !inLiveResize else { return }
            guard reported else { return measure() }
            settling?.cancel()
            settling = Task { [weak self] in
                try? await Task.sleep(for: Self.settle)
                guard let self, !Task.isCancelled, !inLiveResize else { return }
                measure()
            }
        }

        override func viewDidEndLiveResize() {
            super.viewDidEndLiveResize()
            measure()
        }

        @objc private func changed(_ notification: Notification) { measure() }

        private func measure() {
            settling?.cancel()
            guard let window, bounds.width > 0, bounds.height > 0 else { return }
            let scale = window.backingScaleFactor
            reported = true
            report(Reading(box: CGSize(width: (bounds.width * scale).rounded(.up), height: (bounds.height * scale).rounded(.up)), colorSpace: window.colorSpace?.cgColorSpace, dynamicRange: WindowMetrics.dynamicRange(headroom: window.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1)))
        }
    }
}
