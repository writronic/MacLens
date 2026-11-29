import AppKit
import CoreGraphics
import CoreLocation
import CoreVideo
import MapKit
import QuartzCore
import SwiftUI
import VisionKit

enum Availability {
    nonisolated static var systemCentersWindows: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    nonisolated static var systemClosesTabGroups: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    static var decodesHighDynamicRange: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    static func locksDisplayMode(_ toolbar: NSToolbar) {
        if #available(macOS 15, *) { toolbar.allowsDisplayModeCustomization = false }
    }

    static var keyCapRadius: CGFloat {
        if #available(macOS 26, *) { return 6 }
        return 5
    }

    static var quaternaryFill: NSColor {
        if #available(macOS 14, *) { return .quaternarySystemFill }
        return .quaternaryLabelColor
    }

    static func showsExtendedRange(_ layer: CALayer, _ on: Bool) {
        if #available(macOS 26, *) {
            layer.preferredDynamicRange = on ? .high : .standard
        } else if #available(macOS 14, *) {
            layer.wantsExtendedDynamicRangeContent = on
        }
    }

    static func wantsExtendedRange(_ layer: CALayer) -> Bool {
        if #available(macOS 26, *) { return layer.preferredDynamicRange == .high }
        if #available(macOS 14, *) { return layer.wantsExtendedDynamicRangeContent }
        return false
    }

    static func frameTicks(for view: NSView, _ tick: @escaping @MainActor (CFTimeInterval) -> Void) -> AnyObject? {
        if #available(macOS 14, *) {
            let link = view.displayLink(target: FrameTarget(tick), selector: #selector(FrameTarget.step(_:)))
            link.add(to: .main, forMode: .common)
            return ViewFrameLink(link)
        }
        var made: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&made) == kCVReturnSuccess, let link = made else { return nil }
        if let screen = view.window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            CVDisplayLinkSetCurrentCGDisplay(link, screen.uint32Value)
        }
        CVDisplayLinkSetOutputHandler(link) { _, _, output, _, _ in
            let scale = output.pointee.videoTimeScale
            guard scale > 0 else { return kCVReturnSuccess }
            let duration = CFTimeInterval(output.pointee.videoRefreshPeriod) / CFTimeInterval(scale)
            Task { @MainActor in tick(duration) }
            return kCVReturnSuccess
        }
        guard CVDisplayLinkStart(link) == kCVReturnSuccess else { return nil }
        return CoreVideoFrameLink(link)
    }
}

private final class FrameTarget: NSObject {
    private let tick: @MainActor (CFTimeInterval) -> Void

    init(_ tick: @escaping @MainActor (CFTimeInterval) -> Void) {
        self.tick = tick
    }

    @available(macOS 14, *)
    @objc func step(_ link: CADisplayLink) {
        tick(link.targetTimestamp - link.timestamp)
    }
}

@available(macOS 14, *)
private nonisolated final class ViewFrameLink {
    private let link: CADisplayLink

    init(_ link: CADisplayLink) {
        self.link = link
    }

    deinit { link.invalidate() }
}

private nonisolated final class CoreVideoFrameLink {
    private let link: CVDisplayLink

    init(_ link: CVDisplayLink) {
        self.link = link
    }

    deinit { CVDisplayLinkStop(link) }
}

extension Availability {
    static func selectedLiveText(in overlay: ImageAnalysisOverlayView) -> String? {
        if #available(macOS 14, *) { return overlay.selectedText }
        return overlay.spokenSelection
    }

    static func showsLiveTextMenu(_ overlay: ImageAnalysisOverlayView, at point: CGPoint) -> Bool {
        if #available(macOS 14, *) { return true }
        return overlay.hasInteractiveItem(at: point)
    }
}

extension Availability {
    static func mapItem(at coordinate: CLLocationCoordinate2D, name: String?) -> MKMapItem {
        let item: MKMapItem
        if #available(macOS 26, *) {
            item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        }
        item.name = name
        return item
    }

    static func coordinate(of item: MKMapItem) -> CLLocationCoordinate2D {
        if #available(macOS 26, *) { return item.location.coordinate }
        return item.placemark.coordinate
    }
}

extension Availability {
    @ViewBuilder
    static func slider(value: Binding<Double>, in range: ClosedRange<Double>, neutral: Double, label: Text, onEditingChanged: @escaping (Bool) -> Void) -> some View {
        if #available(macOS 26, *) {
            Slider(value: value, in: range, neutralValue: neutral, label: { label }, onEditingChanged: onEditingChanged)
        } else {
            Slider(value: value, in: range, label: { label }, onEditingChanged: onEditingChanged)
        }
    }
}

extension Availability {
    static var tertiaryFill: NSColor {
        if #available(macOS 14, *) { return .tertiarySystemFill }
        return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.13) }
    }

    static var statusBarSide: CGFloat {
        if #available(macOS 26, *) { return 14 }
        return 16
    }

    @ViewBuilder
    static func statusButtonFace(active: Bool, lit: Bool) -> some View {
        if #available(macOS 26, *) {
            Capsule()
                .fill(Color(nsColor: lit ? tertiaryFill : active ? quaternaryFill : .clear))
                .glassEffect(.regular, in: Capsule())
        } else {
            RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: lit || active ? tertiaryFill : quaternaryFill))
        }
    }

    @ViewBuilder
    static func statusCapsule(_ content: some View) -> some View {
        if #available(macOS 26, *) {
            content.clipShape(Capsule()).glassEffect(.regular, in: Capsule())
        } else {
            content.background(Color(nsColor: quaternaryFill)).clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    @ViewBuilder
    static func statusFactsBox(_ content: some View) -> some View {
        if #available(macOS 26, *) {
            content
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Color(nsColor: quaternaryFill), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        } else {
            content.frame(height: 26)
        }
    }

    @ViewBuilder
    static func titleField(_ content: some View) -> some View {
        if #available(macOS 26, *) {
            content
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Color(nsColor: quaternaryFill), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        } else {
            content
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    static func viewerToolbar(_ content: some View, _ bar: ViewerToolbar) -> some View {
        if #available(macOS 26, *) {
            content.toolbar { SpacedViewerToolbar(bar: bar) }
        } else {
            content.toolbar { bar }
        }
    }

    @ViewBuilder
    static func titleToolbar(_ content: some View, field: some View) -> some View {
        if #available(macOS 26, *) {
            content.toolbar { ToolbarItem(id: "title", placement: .principal) { field }.sharedBackgroundVisibility(.hidden) }
        } else {
            content.toolbar { ToolbarItem(id: "title", placement: .principal) { field } }
        }
    }
}
