import CoreGraphics

nonisolated enum ZoomMath {
    static let landing: CGFloat = 0.05
    static let lowest: CGFloat = 0.09
    static let highest: CGFloat = 32

    static func fit(_ picture: CGSize, in window: CGSize, enlarges: Bool, mode: FitMode, bar: CGFloat) -> CGFloat {
        guard picture.width > 0, picture.height > 0, window.width > 0, window.height > 0 else { return 1 }
        let whole: CGFloat
        switch mode {
        case .window: whole = min(window.width / picture.width, window.height / picture.height)
        case .width: whole = widthFit(picture, in: window, bar: bar)
        case .height: whole = heightFit(picture, in: window, bar: bar)
        case .fill: return max(window.width / picture.width, window.height / picture.height)
        }
        return enlarges ? whole : min(whole, 1)
    }

    private static func widthFit(_ picture: CGSize, in window: CGSize, bar: CGFloat) -> CGFloat {
        let scrolls = picture.height * window.width / picture.width > window.height
        return max(window.width - (scrolls ? bar : 0), 1) / picture.width
    }

    private static func heightFit(_ picture: CGSize, in window: CGSize, bar: CGFloat) -> CGFloat {
        let scrolls = picture.width * window.height / picture.height > window.width
        return max(window.height - (scrolls ? bar : 0), 1) / picture.height
    }

    static func bounds(fit: CGFloat, noZoomBelowFit: Bool) -> ClosedRange<CGFloat> {
        (noZoomBelowFit ? fit : fit * lowest)...max(highest, fit)
    }

    static func stepped(_ zoom: CGFloat, zoomingIn: Bool, fit: CGFloat, percent: CGFloat = CGFloat(ZoomOptions.step.fallback)) -> CGFloat {
        let factor = 1 + percent / 100
        return reaching(zoomingIn ? zoom * factor : zoom / factor, from: zoom, fit: fit)
    }

    static func swiped(_ zoom: CGFloat, delta: CGFloat, speed: CGFloat, fit: CGFloat) -> CGFloat {
        reaching(zoom * max(1 + delta * speed / 15, 0.5), from: zoom, fit: fit)
    }

    private static func reaching(_ next: CGFloat, from zoom: CGFloat, fit: CGFloat) -> CGFloat {
        guard next != zoom else { return zoom }
        let zoomingIn = next > zoom
        let ahead = [fit, 1].filter { zoomingIn ? $0 > zoom : $0 < zoom }
        let reached = ahead.filter { (zoomingIn ? $0 <= next : $0 >= next) || near(next, $0) }
        return reached.min { abs($0 - zoom) < abs($1 - zoom) } ?? next
    }

    static func landed(_ zoom: CGFloat, fit: CGFloat) -> CGFloat {
        [fit, 1].first { near(zoom, $0) } ?? zoom
    }

    static func smart(_ zoom: CGFloat, fit: CGFloat) -> CGFloat {
        guard isFitted(zoom, fit: fit) else { return fit }
        return fit >= 1 ? fit * 2 : 1
    }

    static func isFitted(_ zoom: CGFloat, fit: CGFloat) -> Bool {
        abs(zoom - fit) <= fit * 0.0001
    }

    private static func near(_ zoom: CGFloat, _ mark: CGFloat) -> Bool {
        abs(zoom / mark - 1) <= landing
    }
}
