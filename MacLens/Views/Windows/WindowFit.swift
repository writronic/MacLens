import AppKit
import CoreGraphics

nonisolated enum WindowFit {
    struct Screen: Equatable {
        var visible: CGRect
        var scale: CGFloat
    }

    static let minimumContent = CGSize(width: 200, height: 100)

    static func heldBox(on screen: Screen, margin: CGFloat) -> CGSize {
        CGSize(
            width: (max(screen.visible.width - 2 * margin, 0) * screen.scale).rounded(.up),
            height: (max(screen.visible.height - 2 * margin, 0) * screen.scale).rounded(.up)
        )
    }

    static func frame(picture: CGSize, screen: Screen, margin: CGFloat, chrome: CGSize, reserved: CGSize, enlarges: Bool, current: CGRect, centered: Bool) -> CGRect {
        let visible = screen.visible
        let room = CGSize(
            width: visible.width - 2 * margin - chrome.width - reserved.width,
            height: visible.height - 2 * margin - chrome.height - reserved.height
        )
        let factor = room.width > 0 && room.height > 0 ? ZoomMath.fit(picture, in: room, enlarges: enlarges, mode: .window, bar: 0) : 0
        let width = onGrid(max(picture.width * factor, minimumContent.width) + chrome.width + reserved.width, screen.scale)
        let height = onGrid(max(picture.height * factor, minimumContent.height) + chrome.height + reserved.height, screen.scale)
        let x = centered ? visible.midX - width / 2 : current.minX
        let y = centered ? visible.midY - height / 2 : current.maxY - height
        return CGRect(
            x: onGrid(max(min(x, visible.maxX - width), visible.minX), screen.scale),
            y: onGrid(min(max(y, visible.minY), visible.maxY - height), screen.scale),
            width: width,
            height: height
        )
    }

    private static func onGrid(_ value: CGFloat, _ scale: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }
}

struct WindowFacts {
    var frame: CGRect
    var chrome: CGSize
    var screen: WindowFit.Screen?
    var isMiniaturized: Bool
    var isFullScreen: Bool
    var isZoomed: Bool

    init(frame: CGRect, chrome: CGSize, screen: WindowFit.Screen?, isMiniaturized: Bool = false, isFullScreen: Bool = false, isZoomed: Bool = false) {
        self.frame = frame
        self.chrome = chrome
        self.screen = screen
        self.isMiniaturized = isMiniaturized
        self.isFullScreen = isFullScreen
        self.isZoomed = isZoomed
    }

    init(of window: NSWindow) {
        let selected = window.tabGroup?.selectedWindow ?? window
        let content = selected.contentLayoutRect.size
        self.init(
            frame: window.frame,
            chrome: CGSize(width: selected.frame.width - content.width, height: selected.frame.height - content.height),
            screen: window.screen.map(WindowFit.Screen.init(of:)),
            isMiniaturized: window.isMiniaturized,
            isFullScreen: window.styleMask.contains(.fullScreen),
            isZoomed: window.isZoomed
        )
    }
}

extension WindowFit.Screen {
    init(of screen: NSScreen) {
        self.init(visible: screen.visibleFrame, scale: screen.backingScaleFactor)
    }
}
