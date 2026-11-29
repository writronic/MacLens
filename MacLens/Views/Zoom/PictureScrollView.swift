import AppKit
import Combine
import CoreGraphics
import MacLensInterface
import SwiftUI

struct ZoomedPicture: View {
    let decoded: DecodedImage
    let request: ImageRequest
    let orientation: Orientation
    let zoom: ZoomModel
    var rendered = false
    var renderDetail: CGImage?
    var slideshow = false
    var rotates = true
    var partner: SidePartner?
    let step: @MainActor (Int) -> Void
    let turn: @MainActor (Int) -> Void
    var perform: @MainActor (Action, TimeInterval) -> Void = { _, _ in }
    @AppStorage(ZoomOptions.noZoomBelowFit.key) private var noZoomBelowFit = ZoomOptions.noZoomBelowFit.fallback
    @AppStorage(ZoomOptions.enlargesSmallPictures.key) private var enlargesSmallPictures = ZoomOptions.enlargesSmallPictures.fallback
    @AppStorage(ZoomOptions.resetsOnPictureChange.key) private var resetsOnPictureChange = ZoomOptions.resetsOnPictureChange.fallback
    @AppStorage(ZoomOptions.speed.key) private var speed = ZoomOptions.speed.fallback
    @AppStorage(ZoomOptions.step.key) private var zoomStep = ZoomOptions.step.fallback
    @AppStorage(ZoomOptions.doubleClick.key) private var doubleClick = ZoomOptions.doubleClick.fallback
    @AppStorage(ZoomOptions.fit.key) private var fit = ZoomOptions.fit.fallback
    @AppStorage(ZoomOptions.animates.key) private var animates = ZoomOptions.animates.fallback
    @AppStorage(ZoomOptions.sharpPixels.key) private var sharpPixels = ZoomOptions.sharpPixels.fallback
    @AppStorage(ZoomOptions.showsNavigator.key) private var showsNavigator = ZoomOptions.showsNavigator.fallback
    @AppStorage(KeymapOptions.scrolling.key) private var scrolling = KeymapOptions.scrolling.fallback
    @AppStorage(ViewToolsOptions.background.key) private var background = ViewToolsOptions.background.fallback
    @AppStorage(ViewToolsOptions.backgroundFillsPictureOnly.key) private var fillsPictureOnly = ViewToolsOptions.backgroundFillsPictureOnly.fallback
    @AppStorage(ViewToolsOptions.checkerboardOnlyBehindTransparency.key) private var checkerboardOnlyBehindTransparency = ViewToolsOptions.checkerboardOnlyBehindTransparency.fallback
    @AppStorage(ViewToolsOptions.clicksStepPictures.key) private var clicksStepPictures = ViewToolsOptions.clicksStepPictures.fallback
    @ObservedObject private var keymaps = StoredKeymap.shared

    var body: some View {
        PictureScrollView(
            decoded: decoded,
            request: request,
            orientation: orientation,
            options: ZoomOptions(
                noZoomBelowFit: noZoomBelowFit,
                enlargesSmallPictures: enlargesSmallPictures,
                resetsOnPictureChange: resetsOnPictureChange,
                speed: ZoomOptions.speed.checked(speed),
                step: ZoomOptions.step.checked(zoomStep),
                doubleClick: doubleClick,
                fit: fit,
                animates: animates,
                sharpPixels: sharpPixels
            ),
            zoom: zoom,
            keymap: keymaps.keymap,
            scrolling: scrolling,
            background: background,
            fillsPictureOnly: fillsPictureOnly,
            checkerboardOnlyBehindTransparency: checkerboardOnlyBehindTransparency,
            clicksStepPictures: clicksStepPictures,
            rendered: rendered,
            renderDetail: renderDetail,
            slideshow: slideshow,
            rotates: rotates,
            partner: partner,
            step: step,
            turn: turn,
            perform: perform
        )
        .overlay(alignment: .bottomTrailing) {
            if showsNavigator, !slideshow {
                let pair = partner.map { SidePair.layout(decoded.pointSize, $0.decoded.pointSize) }
                ZoomNavigator(image: decoded.image, partner: partner?.decoded.image, share: pair.map { $0.first.width / max($0.size.width, 1) } ?? 1, aspect: ZoomNavigator.aspect(of: pair?.size ?? decoded.pointSize, orientation: orientation), orientation: orientation, zoom: zoom)
            }
        }
    }
}

struct PictureScrollView: NSViewRepresentable {
    let decoded: DecodedImage
    let request: ImageRequest
    let orientation: Orientation
    let options: ZoomOptions
    let zoom: ZoomModel
    let keymap: Keymap
    let scrolling: KeymapOptions.Scrolling
    var background = PictureBackground.windowColor
    var fillsPictureOnly = false
    var checkerboardOnlyBehindTransparency = true
    var clicksStepPictures = false
    var rendered = false
    var renderDetail: CGImage?
    var slideshow = false
    var rotates = true
    var partner: SidePartner?
    let step: @MainActor (Int) -> Void
    let turn: @MainActor (Int) -> Void
    var perform: @MainActor (Action, TimeInterval) -> Void = { _, _ in }

    func makeCoordinator() -> ZoomModel { zoom }

    func makeNSView(context: Context) -> PictureScroller { PictureScroller(frame: .zero) }

    func updateNSView(_ scroller: PictureScroller, context: Context) {
        scroller.stepPicture = step
        scroller.turnPicture = turn
        scroller.performAction = perform
        scroller.keymap = keymap
        scroller.scrolling = scrolling
        scroller.background = background
        scroller.fillsPictureOnly = fillsPictureOnly
        scroller.checkerboardOnlyBehindTransparency = checkerboardOnlyBehindTransparency
        scroller.slideshow = slideshow
        scroller.rotates = rotates
        scroller.pointer.clicksStep = clicksStepPictures
        scroller.enterFullScreen = { [weak scroller] in scroller?.window?.toggleFullScreen(nil) }
        scroller.rendered = rendered
        scroller.show(decoded, request: request, scale: context.environment.displayScale, options: options, orientation: orientation, partner: partner)
        if let renderDetail { scroller.adoptRender(renderDetail) }
        LiveTextOverlay.follow(scroller, showing: decoded, for: request, turned: orientation)
        Task { zoom.attach(scroller) }
    }

    static func dismantleNSView(_ scroller: PictureScroller, coordinator: ZoomModel) {
        Task { coordinator.detach(scroller) }
    }
}
